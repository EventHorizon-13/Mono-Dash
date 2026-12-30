#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
swiftc -swift-version 5 App/Features/Files/FileWireProtocols.swift App/Features/System/SystemModels.swift App/Core/ProfileMetrics.swift Tools/PortableContracts.swift -o "$t/data"
"$t/data"
if [[ $(uname) == Linux ]]; then
  # The parser alone accepts @State var a=false,b=false, but Xcode rejects it.
  # Inspect real Swift syntax nodes (including nested commas in expressions).
  swift_host=$(swiftc -print-target-info | python3 -c 'import json,sys; print(json.load(sys.stdin)["paths"]["runtimeResourcePath"]+"/host")')
  swiftc -I "$swift_host" -L "$swift_host" -Xlinker -rpath -Xlinker "$swift_host" Tools/check_wrapped_bindings.swift -o "$t/check-wrappers"
  find App Extensions Tests UITests -name '*.swift' -print0 | xargs -0 "$t/check-wrappers" --check
  swiftc -swift-version 5 App/Features/Operations/OperationsContracts.swift Tests/OperationsContractProbe.swift -o "$t/ops"
  "$t/ops"
fi
python3 Tools/surface_map.py --check
