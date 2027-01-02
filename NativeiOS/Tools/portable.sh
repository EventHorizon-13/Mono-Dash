#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
swiftc -swift-version 5 App/Features/Files/FileWireProtocols.swift App/Features/System/SystemModels.swift App/Core/ProfileMetrics.swift App/Features/Services/ServiceSummary.swift Tools/PortableContracts.swift -o "$t/data"
"$t/data"
if [[ $(uname) == Linux ]]; then
  # The parser alone accepts @State var a=false,b=false, but Xcode rejects it.
  # Inspect real Swift syntax nodes (including nested commas in expressions).
  swift_host=$(swiftc -print-target-info | python3 -c 'import json,sys; print(json.load(sys.stdin)["paths"]["runtimeResourcePath"]+"/host")')
  swiftc -I "$swift_host" -L "$swift_host" -Xlinker -rpath -Xlinker "$swift_host" Tools/check_wrapped_bindings.swift -o "$t/check-wrappers"
  find App Extensions Tests UITests -name '*.swift' -print0 | xargs -0 "$t/check-wrappers" --check
  swiftc -swift-version 5 App/Features/Operations/OperationsContracts.swift Tests/OperationsContractProbe.swift -o "$t/ops"
  "$t/ops"
  # Exercise exactly the model XCTest methods used by the iPhone target. The
  # UIKit integration tests in the same source still run exclusively on iOS.
  swiftc -swift-version 5 -enable-testing -emit-library -emit-module -module-name MonoNative \
    -emit-module-path "$t/MonoNative.swiftmodule" App/Features/Files/CodeSyntax.swift \
    App/Features/Files/CodeFolding.swift -o "$t/libMonoNative.so"
  python3 - "$t/main.swift" <<'PY_EDITOR_TESTS'
import pathlib,re,sys
source=pathlib.Path('Tests/CodeEditorTests.swift').read_text().split('#if canImport(UIKit)')[0]
methods=re.findall(r"^    func (test\w+)\(\) \{",source,re.M)
assert len(methods)>=9 and len(set(methods))==len(methods)
entries=",\n".join(f'("{m}", CodeEditorTests.{m})' for m in methods)
pathlib.Path(sys.argv[1]).write_text('import XCTest\nXCTMain([testCase([\n'+entries+'\n])])\n')
PY_EDITOR_TESTS
  swiftc -swift-version 5 -I "$t" -L "$t" -lMonoNative -Xlinker -rpath -Xlinker "$t" \
    Tests/CodeEditorTests.swift "$t/main.swift" -o "$t/editor-tests"
  "$t/editor-tests"
fi
python3 Tools/check_icons.py
python3 Tools/surface_map.py --check
