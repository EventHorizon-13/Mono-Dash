#!/usr/bin/env python3
"""CI-only, narrow Xcode approval of a reviewed build-tool plug-in. Never disable validation."""
import hashlib
import json
import os
import pwd
from pathlib import Path
import subprocess
import sys
import tempfile

REV = "2ac12e98beadedc67cd56e622285a38f369075b8"
ENTRY = {"fingerprint": REV, "packageIdentity": "swiftterm", "targetName": "SwiftTermBuildInfoPlugin"}
FILES = {
    "Package.swift": "448fef1d90cfb8387efb3029709e38c9943b7e0795eeea6f5958337422d27422",
    "Plugins/SwiftTermBuildInfoPlugin/plugin.swift": "f687340542eeea5a4a3eb596b137aebc269460281a67b3105b37f2604ab02eef",
    "Sources/SwiftTermBuildInfoGenerator/BuildInfoGenerator.swift": "ff30c1359fbd8ec1ae8e43dc20366c007b6c5e342e73060921246c0342369cdd",
    "Sources/SwiftTermBuildInfoGenerator/TerminfoSource.swift": "340baf55bbf94fd4ea7db600c1d2a646fbb3fb9053a2138afe5432ce28dd75f1",
    "Sources/SwiftTermBuildInfoGenerator/XtgettcapTableGenerator.swift": "02467e6425e37418c0a0f079dfcb193b88443d686079670cafedd720162fad0f",
    "swifterm-terminfo": "7819298c1e79b7ba292960fbab41d6604240cf9111f7f3617b775701e008276b",
}

def verify_sources(checkout):
    actual = {"Package.swift","swifterm-terminfo"}
    for base in ("Plugins/SwiftTermBuildInfoPlugin", "Sources/SwiftTermBuildInfoGenerator"):
        actual.update(p.relative_to(checkout).as_posix() for p in (checkout/base).rglob("*") if p.is_file() or p.is_symlink())
    if actual != set(FILES):
        raise ValueError("Plug-in sources changed; human review required")
    for name, want in FILES.items():
        p = checkout/name
        if p.is_symlink() or hashlib.sha256(p.read_bytes()).hexdigest() != want:
            raise ValueError("Reviewed build input mismatch: " + name)

def merge_approval(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    entries = json.loads(path.read_text()) if path.exists() else []
    if not isinstance(entries,list) or not all(isinstance(x,dict) for x in entries):
        raise ValueError("Unexpected SwiftPM approval file format")
    # Xcode keys permissions by package + target. Keep our reviewed revision
    # first; do not leave an older grant for the same plug-in active.
    remaining=[x for x in entries if not (str(x.get("packageIdentity","")).lower()==ENTRY["packageIdentity"] and x.get("targetName")==ENTRY["targetName"])]
    updated=[ENTRY,*remaining]
    if entries != updated:
        entries = updated
        with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as temp:
            json.dump(entries,temp,indent=2);temp.write("\n");tmp=Path(temp.name)
        os.replace(tmp, path)

def main():
    if os.getenv("GITHUB_ACTIONS") != "true" or os.getenv("RUNNER_ENVIRONMENT") != "github-hosted" or os.getenv("RUNNER_OS") != "macOS":
        raise SystemExit("Refusing to change any personal machine; use the Xcode Trust dialog locally.")
    checkouts=Path(sys.argv[1])
    matches=[p for p in checkouts.iterdir() if p.name.lower()=="swiftterm" and p.is_dir()]
    if len(matches)!=1: raise SystemExit("Cannot identify unique SwiftTerm checkout")
    checkout=matches[0]
    actual=subprocess.check_output(["git","-C",str(checkout),"rev-parse","HEAD"],text=True).strip()
    if actual != REV: raise SystemExit("SwiftTerm revision changed; review required")
    verify_sources(checkout)
    home=Path(os.environ.get("CFFIXED_USER_HOME") or pwd.getpwuid(os.getuid()).pw_dir)
    merge_approval(home/"Library/org.swift.swiftpm/security/plugins.json")
    print("Approved only SwiftTermBuildInfoPlugin at reviewed SwiftTerm "+REV+"; package and macro validation remain enabled.")
if __name__=="__main__": main()
