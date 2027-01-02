#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export HOMEBREW_NO_AUTO_UPDATE=1
stage=${1:-all}
XCODE_PATH=$(python3 - <<'PY'
import glob, subprocess
options=[]
for a in glob.glob('/Applications/Xcode*.app'):
 try:
  v=subprocess.check_output([a+'/Contents/Developer/usr/bin/xcodebuild','-version'],stderr=subprocess.DEVNULL,text=True).splitlines()[0].split()[1]
  nums=tuple(int(x) for x in v.split('.') if x.isdigit())
  if nums and nums[0]==26:options.append((nums,a))
 except Exception: pass
if not options:raise SystemExit('No Xcode 26 installation; refusing to validate with another SDK')
print(max(options)[1]+'/Contents/Developer')
PY
)
export DEVELOPER_DIR="$XCODE_PATH"
common=(-project MonoNative.xcodeproj -scheme MonoNative -derivedDataPath "$PWD/out/dd")
mkdir -p out
generate_project() {
# Homebrew has no Intel bottle on Sequoia for recent XcodeGen releases.
# Use upstream's checksum-pinned universal binary (x86_64 + arm64), not
# a new cold source build or a third-party downloader on every ephemeral Mac.
if [[ -n "${GITHUB_ACTIONS:-}" ]] || ! command -v xcodegen >/dev/null; then
  local tools="$PWD/out/project-tools"; mkdir -p "$tools"
  local url='https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip'
  local download=(--proto '=https' --proto-redir '=https' --tlsv1.2 --max-time 100 -fsSL -o "$tools/xcodegen.zip")
  # Some hosted Macs time out connecting to the GitHub release CDN.
  # Give IPv4 a separate, bounded retry before failing the project step.
  if ! curl "${download[@]}" --connect-timeout 15 --retry 1 "$url"; then
    echo 'Retrying the pinned XcodeGen release over IPv4' >&2
    curl "${download[@]}" --ipv4 --connect-timeout 30 --retry 2 --retry-max-time 100 "$url"
  fi
  printf '%s  %s\n' '85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b' "$tools/xcodegen.zip" | shasum -a 256 -c -
  /usr/bin/unzip -qo "$tools/xcodegen.zip" -d "$tools"
  export PATH="$tools/xcodegen/bin:$PATH"
fi
xcodegen --version; xcodebuild -version; xcodebuild -showsdks
xcodegen generate --spec project.yml
}
prepare() {
generate_project
bash Tools/portable.sh
SIM=$(python3 - <<'PY'
import json,subprocess
def read(args):return json.loads(subprocess.check_output(['xcrun','simctl','list']+args+['--json'],timeout=40))
r=[x for x in read(['runtimes'])['runtimes'] if x.get('isAvailable') and 'iOS' in x['identifier'] and str(x.get('version','')).startswith('26.')]
if not r: raise SystemExit('No available iOS 26 Simulator runtime')
rt=max(r,key=lambda x:tuple(int(t) for t in x['version'].split('.')))['identifier']
ds=[x for x in read(['devices'])['devices'].get(rt,[]) if x.get('isAvailable') and 'iPhone' in x['name']]
if ds: print(next((d for d in ds if d['name']=='iPhone 17'),ds[0])['udid'])
else:
 typ=next(t['identifier'] for t in read(['devicetypes'])['devicetypes'] if t['name']=='iPhone 17')
 print(subprocess.check_output(['xcrun','simctl','create','Mono-26',typ,rt],text=True,timeout=45).strip())
PY
)

printf '%s\n' "$SIM" >out/simulator.udid
{ uname -m; sw_vers; df -h /; xcodebuild -version; xcrun simctl list runtimes; xcrun simctl list devices | grep -F "$SIM"; } | tee out/simulator-environment.txt
# CI waits for the UI system to finish booting before starting heavy compile.
# bootstatus -b below handles already-booted and shutdown devices alike.
}
sim_id() {
  if [[ ! -s out/simulator.udid ]]; then echo "Missing prepared simulator ID" >&2; return 1; fi
  cat out/simulator.udid
}
resolve_packages() {
  local destination
  if [[ ${1:-sim} == device ]]; then destination="generic/platform=iOS"; else destination="platform=iOS Simulator,id=$(sim_id)"; fi
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
    xcodebuild "${common[@]}" -destination "$destination" -resolvePackageDependencies | tee out/packages.log
    python3 Tools/approve_swiftterm_plugin.py "$PWD/out/dd/SourcePackages/checkouts"
  fi
}
compile_tests() {
  local sim; sim=$(sim_id)
  # Report independent source-file diagnostics in one run; failures still fail
  # this stage and cannot unlock simulator tests or a verified install artifact.
  xcodebuild "${common[@]}" -destination "platform=iOS Simulator,id=$sim" -parallel-testing-enabled NO \
    'OTHER_SWIFT_FLAGS=$(inherited) -continue-building-after-errors' build-for-testing | tee out/compile.log
}
wait_for_boot() {
  local sim; sim=$(sim_id)
  # An unavailable runner must not leave CI indefinitely silent at bootstatus.
  python3 - "$sim" <<'PY_SIM_BOOT'
import subprocess,sys
sim=sys.argv[1]
try:
    subprocess.run(["xcrun","simctl","bootstatus",sim,"-b"],timeout=300,check=True)
except (subprocess.TimeoutExpired,subprocess.CalledProcessError):
    with open("out/simulator-boot-tail.log","w") as log:
        for command in (["xcrun","simctl","list","devices","booted"], ["/usr/bin/log","show","--last","2m","--style","compact","--predicate",'process == "CoreSimulatorService" AND (eventMessage CONTAINS[c] "error" OR eventMessage CONTAINS[c] "failed")']):
            try:
                result=subprocess.run(command,timeout=12,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
                tail="\n".join(result.stdout.splitlines()[-80:])
                print(tail,file=log); print(tail)
            except (subprocess.TimeoutExpired,OSError) as exc:
                print(str(exc),file=log)
    print("Simulator failed to reach booted+ready within five minutes.",file=sys.stderr)
    raise SystemExit(1)
PY_SIM_BOOT
}
run_tests() {
  local suite="$1" sim allowance bundle target output; sim=$(sim_id)
  case "$suite" in
    unit) allowance=120; bundle=NativeUnit; target=MonoNativeTests; output=unit ;;
    ui) allowance=360; bundle=NativeUI; target=MonoNativeUITests; output=ui ;;
    *) echo "Unknown test suite: $suite" >&2; return 64 ;;
  esac
  python3 Tools/panel_fixture.py >"out/fixture-$suite.log" 2>&1 & FIXTURE=$!
  trap 'kill "$FIXTURE" 2>/dev/null || true' EXIT
  for i in $(seq 1 40); do if curl -fsS http://127.0.0.1:18437/health >/dev/null; then break; fi; sleep 0.25; done
  curl -fsS http://127.0.0.1:18437/health
  echo "Starting $suite on the prepared real iPhone Simulator; coverage enabled."
  xcodebuild "${common[@]}" -destination "platform=iOS Simulator,id=$sim" \
    -parallel-testing-enabled NO -test-timeouts-enabled YES \
    -default-test-execution-time-allowance "$allowance" -maximum-test-execution-time-allowance "$allowance" \
    "-only-testing:$target" -resultBundlePath "$PWD/out/$bundle.xcresult" \
    test-without-building 2>&1 | tee "out/$output-tests.log"
  kill "$FIXTURE" 2>/dev/null || true
  trap - EXIT
}
export_evidence() {
  for b in NativeUnit NativeUI NativeTests; do
    if [[ -d "out/$b.xcresult" ]]; then
      mkdir -p "$PWD/out/screens/$b"
      xcrun xcresulttool export attachments --path "$PWD/out/$b.xcresult" --output-path "$PWD/out/screens/$b" || true
    fi
  done
}
package_device() {
xcodebuild "${common[@]}" -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build | tee out/device.log
mkdir -p out/Payload
ditto out/dd/Build/Products/Release-iphoneos/MonoNative.app out/Payload/MonoNative.app
test -f out/Payload/MonoNative.app/MonoNative
test -d out/Payload/MonoNative.app/PlugIns/MonoNativeWidgets.appex
# Check the packaged binary and deployment target, not just the project spec.
for binary in out/Payload/MonoNative.app/MonoNative out/Payload/MonoNative.app/PlugIns/MonoNativeWidgets.appex/MonoNativeWidgets; do
  archs=$(xcrun lipo -archs "$binary")
  echo "$binary architectures: $archs"
  case " $archs " in
    *" arm64 "*) ;;
    *) echo "Missing arm64 in $binary" >&2; exit 1 ;;
  esac
done
xcrun otool -L out/Payload/MonoNative.app/MonoNative > out/native-linkage.txt
python3 - <<'PY_VERIFY_APP'
import pathlib, plistlib
app=pathlib.Path('out/Payload/MonoNative.app')
info=plistlib.loads((app/'Info.plist').read_bytes())
assert info.get('MinimumOSVersion','').split('.')[0]=='26',info.get('MinimumOSVersion')
assert not any(k in info for k in ('MonoRevenueCatPublicKey','MonoUnlimitedProductIDs','MonoBetaURL'))
assert info.get('CFBundleIdentifier'), 'Missing main target identifier'
assert not list(app.rglob('Flutter.framework')), 'Flutter engine present in native package'
assert not list(app.rglob('flutter_assets')), 'Flutter assets present in native package'
deps=pathlib.Path('out/native-linkage.txt').read_text()
assert 'Flutter.framework' not in deps
for license in ('MonoDash-GPL.txt','SwiftTerm-LICENSE.txt','SwiftPackages-Notices.txt'):
 assert list(app.rglob(license)), 'Missing third-party notice: '+license
print('Verified device architecture (arm64), iOS 26 minimum, native target and bundled licenses.')
PY_VERIFY_APP
(cd out && /usr/bin/zip -qry MonoDash-iOS26-unsigned.ipa Payload && shasum -a 256 MonoDash-iOS26-unsigned.ipa > SHA256.txt)

}
case "$stage" in
  project) generate_project ;;
  prepare) prepare ;;
  resolve) resolve_packages ;;
  resolve-device) resolve_packages device ;;
  compile) compile_tests ;;
  boot) wait_for_boot ;;
  unit) run_tests unit ;;
  ui) run_tests ui ;;
  test) wait_for_boot; run_tests unit; run_tests ui ;;
  evidence) export_evidence ;;
  device) package_device ;;
  all) prepare; wait_for_boot; resolve_packages; compile_tests; run_tests unit; run_tests ui; export_evidence; package_device ;;
  *) echo "Usage: $0 [project|prepare|resolve|resolve-device|compile|boot|unit|ui|test|evidence|device|all]" >&2; exit 64 ;;
esac
