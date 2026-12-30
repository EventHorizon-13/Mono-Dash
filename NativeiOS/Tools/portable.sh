#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
swiftc -swift-version 5 App/Features/Files/FileWireProtocols.swift App/Features/System/SystemModels.swift App/Core/ProfileMetrics.swift Tools/PortableContracts.swift -o "$t/data"
"$t/data"
if [[ $(uname) == Linux ]]; then
  swiftc -swift-version 5 App/Features/Operations/OperationsContracts.swift Tests/OperationsContractProbe.swift -o "$t/ops"
  "$t/ops"
fi
python3 Tools/surface_map.py --check
