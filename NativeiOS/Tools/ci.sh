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
prepare() {
# Homebrew has no Intel bottle on Sequoia for recent XcodeGen releases.
# Use upstream's checksum-pinned universal binary (x86_64 + arm64), not
# a new cold source build or a third-party downloader on every ephemeral Mac.
if [[ -n "${GITHUB_ACTIONS:-}" ]] || ! command -v xcodegen >/dev/null; then
  local tools="$PWD/out/project-tools"; mkdir -p "$tools"
  curl --proto '=https' --tlsv1.2 --connect-timeout 15 --retry 2 --max-time 100 -fsSL \
    'https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip' -o "$tools/xcodegen.zip"
  printf '%s  %s\n' '85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b' "$tools/xcodegen.zip" | shasum -a 256 -c -
  /usr/bin/unzip -qo "$tools/xcodegen.zip" -d "$tools"
  export PATH="$tools/xcodegen/bin:$PATH"
fi
xcodegen --version; xcodebuild -version; xcodebuild -showsdks
bash Tools/portable.sh
xcodegen generate --spec project.yml
SIM=$(python3 - <<'PY'
import json,subprocess
def read(args):return json.loads(subprocess.check_output(['xcrun','simctl','list']+args+['--json']))
r=[x for x in read(['runtimes'])['runtimes'] if x.get('isAvailable') and 'iOS' in x['identifier'] and str(x.get('version','')).startswith('26.')]
if not r: raise SystemExit('No available iOS 26 Simulator runtime')
rt=max(r,key=lambda x:tuple(int(t) for t in x['version'].split('.')))['identifier']
ds=[x for x in read(['devices'])['devices'].get(rt,[]) if x.get('isAvailable') and 'iPhone' in x['name']]
if ds: print(ds[0]['udid'])
else:
 typ=next(t['identifier'] for t in read(['devicetypes'])['devicetypes'] if t['name']=='iPhone 17')
 print(subprocess.check_output(['xcrun','simctl','create','Mono-26',typ,rt],text=True).strip())
PY
)

printf '%s\n' "$SIM" >out/simulator.udid
# Let the real simulator boot while SwiftPM and native targets build.
xcrun simctl boot "$SIM" || true
}
sim_id() {
  if [[ ! -s out/simulator.udid ]]; then echo "Missing prepared simulator ID" >&2; return 1; fi
  cat out/simulator.udid
}
resolve_packages() {
  local sim; sim=$(sim_id)
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then
    xcodebuild "${common[@]}" -destination "platform=iOS Simulator,id=$sim" -resolvePackageDependencies | tee out/packages.log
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
run_tests() {
  local sim; sim=$(sim_id)
  xcrun simctl bootstatus "$sim" -b
python3 Tools/panel_fixture.py >out/fixture.log 2>&1 & FIXTURE=$!
trap 'kill "$FIXTURE" 2>/dev/null || true' EXIT
for i in $(seq 1 40); do if curl -fsS http://127.0.0.1:18437/health >/dev/null; then break; fi; sleep 0.25; done
curl -fsS http://127.0.0.1:18437/health

  xcodebuild "${common[@]}" -destination "platform=iOS Simulator,id=$sim" -parallel-testing-enabled NO -resultBundlePath "$PWD/out/NativeTests.xcresult" test-without-building | tee out/tests.log
  kill "$FIXTURE" 2>/dev/null || true
  trap - EXIT
}
export_evidence() {
  if [[ -d out/NativeTests.xcresult ]]; then
    xcrun xcresulttool export attachments --path "$PWD/out/NativeTests.xcresult" --output-path "$PWD/out/screens" || true
  fi
}
package_device() {
xcodebuild "${common[@]}" -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build | tee out/device.log
mkdir -p out/Payload
ditto out/dd/Build/Products/Release-iphoneos/MonoNative.app out/Payload/MonoNative.app
test -f out/Payload/MonoNative.app/MonoNative
test -d out/Payload/MonoNative.app/PlugIns/MonoNativeWidgets.appex
# Check the packaged binary and deployment target, not just the project spec.
xcrun lipo -verify_arch arm64 out/Payload/MonoNative.app/MonoNative
xcrun otool -L out/Payload/MonoNative.app/MonoNative > out/native-linkage.txt
python3 - <<'PY_VERIFY_APP'
import pathlib, plistlib
app=pathlib.Path('out/Payload/MonoNative.app')
info=plistlib.loads((app/'Info.plist').read_bytes())
assert info.get('MinimumOSVersion','').split('.')[0]=='26',info.get('MinimumOSVersion')
assert info.get('CFBundleIdentifier'), 'Missing main target identifier'
assert not list(app.rglob('Flutter.framework')), 'Flutter engine present in native package'
assert not list(app.rglob('flutter_assets')), 'Flutter assets present in native package'
deps=pathlib.Path('out/native-linkage.txt').read_text()
assert 'Flutter.framework' not in deps
for license in ('MonoDash-GPL.txt','RevenueCat-MIT.txt','SwiftTerm-LICENSE.txt','SwiftPackages-Notices.txt'):
 assert list(app.rglob(license)), 'Missing third-party notice: '+license
print('Verified device architecture (arm64), iOS 26 minimum, native target and bundled licenses.')
PY_VERIFY_APP
(cd out && /usr/bin/zip -qry MonoDash-iOS26-unsigned.ipa Payload && shasum -a 256 MonoDash-iOS26-unsigned.ipa > SHA256.txt)

}
case "$stage" in
  prepare) prepare ;;
  resolve) resolve_packages ;;
  compile) compile_tests ;;
  test) run_tests ;;
  evidence) export_evidence ;;
  device) package_device ;;
  all) prepare; resolve_packages; compile_tests; run_tests; export_evidence; package_device ;;
  *) echo "Usage: $0 [prepare|resolve|compile|test|evidence|device|all]" >&2; exit 64 ;;
esac
