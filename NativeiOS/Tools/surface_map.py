"""Track every named Flutter page against a native destination; not a server integration result."""
from pathlib import Path
import sys
here=Path(__file__).resolve().parents[1]
routes={}
def add(names,file):
    for n in names.split():
        assert n not in routes,n
        routes[n]=file
add("servers server_detail more","App/MonoDashApp.swift / App/PanelWorkspace.swift")
add("open_source_licenses app_icon_settings card_style_settings","App/Features/Preferences/PreferencesView.swift")
add("app_lock_settings","App/Features/Preferences/PrivacyGate.swift")
add("app_store","App/Features/Services/Applications.swift")
add("containers container_list","App/Features/Operations/DockerHome.swift")
add("compose_template container_compose image_repo images network","App/Features/Operations/DockerResources.swift")
add("firewall unified_firewall","App/Features/Operations/Firewall.swift")
add("process ssh","App/Features/Operations/HostProcesses.swift")
add("supervisor","App/Features/Operations/Supervisor.swift")
add("cronjob","App/Features/System/CronHome.swift")
add("dashboard disk","App/Features/System/DashboardHome.swift")
add("log_hub login_log operation_log ssh_log system_log task_log toolbox clean_scan","App/Features/System/LogsToolbox.swift")
add("panel panel_settings security alert","App/Features/System/PanelHome.swift")
add("about","App/Features/System/PanelExtras.swift")
add("backup_account","App/Features/System/BackupHome.swift")
add("snapshot","App/Features/System/SnapshotHome.swift")
add("files","App/Features/Files/FilesHome.swift")
add("file_editor","App/Features/Files/FileTextEditor.swift")
add("file_image_viewer","App/Features/Files/FilesTransfers.swift")
add("download_manager","App/Features/Files/FileCollections.swift")
add("in_app_browser database database_performance database_port database_slow_log mysql_management redis_management redis_performance redis_persistence","App/Features/Services/Databases.swift")
add("runtime","App/Features/Services/Runtimes.swift")
add("website_create_proxy website_create_runtime website_create_static website_create_tunnel websites","App/Features/Services/Websites.swift")
add("ssl_manage","App/Features/Services/Certificates.swift")
add("sub_menu","App/PanelWorkspace.swift")
sources=sorted((here.parent/"lib/presentation").rglob("*_page.dart"))
fail=False
lines=["# Native navigation index","","This is a source-level navigation inventory, not a claim of API, entitlement, accessibility, localization, or device test coverage.",
       "The iOS-specific native terminal, Widgets, Live Activities, and sync have no matching Flutter page file and are tested separately.","","| Original page | Native implementation |","|---|---|"]
for source in sources:
    name=source.name.removesuffix("_page.dart")
    if name == "premium_purchase":
        old=source.relative_to(here.parent).as_posix()
        lines.append(f"| [{source.stem}](../{old}) | Omitted. Native server profiles have no paid tier. |")
        continue
    if name not in routes: print("No native mapping:",source,file=sys.stderr);fail=True;continue
    targets=routes[name].split(" / ")
    for t in targets:
        if not (here/t).is_file(): print("Missing:",t,file=sys.stderr);fail=True
    old=source.relative_to(here.parent).as_posix()
    lines.append(f"| [{source.stem}](../{old}) | "+" / ".join(f"[{Path(t).stem}]({t})" for t in targets)+" |")
if fail:sys.exit(1)
body="\n".join(lines)+"\n"
p=here/"SURFACES.md"
if "--check" in sys.argv:
    if p.read_text()!=body:raise SystemExit("Navigation index out of date; run Tools/surface_map.py")
    print(f"{len(sources)} upstream page files accounted for.")
else:p.write_text(body)
