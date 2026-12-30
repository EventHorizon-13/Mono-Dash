# Native navigation index

This is a source-level navigation inventory, not a claim of API, entitlement, accessibility, localization, or device test coverage.
The iOS-specific native terminal, Widgets, Live Activities, and sync have no matching Flutter page file and are tested separately.

| Original page | Native implementation |
|---|---|
| [in_app_browser_page](../lib/presentation/common/components/in_app_browser_page.dart) | [Databases](App/Features/Services/Databases.swift) |
| [sub_menu_page](../lib/presentation/common/components/sub_menu_page.dart) | [PanelWorkspace](App/PanelWorkspace.swift) |
| [app_store_page](../lib/presentation/features/app_store/screens/app_store_page.dart) | [Applications](App/Features/Services/Applications.swift) |
| [compose_template_page](../lib/presentation/features/containers/screens/compose_template_page.dart) | [DockerResources](App/Features/Operations/DockerResources.swift) |
| [container_compose_page](../lib/presentation/features/containers/screens/container_compose_page.dart) | [DockerResources](App/Features/Operations/DockerResources.swift) |
| [container_list_page](../lib/presentation/features/containers/screens/container_list_page.dart) | [DockerHome](App/Features/Operations/DockerHome.swift) |
| [containers_page](../lib/presentation/features/containers/screens/containers_page.dart) | [DockerHome](App/Features/Operations/DockerHome.swift) |
| [image_repo_page](../lib/presentation/features/containers/screens/image_repo_page.dart) | [DockerResources](App/Features/Operations/DockerResources.swift) |
| [images_page](../lib/presentation/features/containers/screens/images_page.dart) | [DockerResources](App/Features/Operations/DockerResources.swift) |
| [network_page](../lib/presentation/features/containers/screens/network_page.dart) | [DockerResources](App/Features/Operations/DockerResources.swift) |
| [cronjob_page](../lib/presentation/features/cronjobs/screens/cronjob_page.dart) | [CronHome](App/Features/System/CronHome.swift) |
| [dashboard_page](../lib/presentation/features/dashboard/screens/dashboard_page.dart) | [DashboardHome](App/Features/System/DashboardHome.swift) |
| [database_page](../lib/presentation/features/databases/screens/database_page.dart) | [Databases](App/Features/Services/Databases.swift) |
| [database_performance_page](../lib/presentation/features/databases/screens/database_performance_page.dart) | [Databases](App/Features/Services/Databases.swift) |
| [database_port_page](../lib/presentation/features/databases/screens/database_port_page.dart) | [Databases](App/Features/Services/Databases.swift) |
| [database_slow_log_page](../lib/presentation/features/databases/screens/database_slow_log_page.dart) | [Databases](App/Features/Services/Databases.swift) |
| [mysql_management_page](../lib/presentation/features/databases/screens/mysql_management_page.dart) | [Databases](App/Features/Services/Databases.swift) |
| [redis_management_page](../lib/presentation/features/databases/screens/redis_management_page.dart) | [Databases](App/Features/Services/Databases.swift) |
| [redis_performance_page](../lib/presentation/features/databases/screens/redis_performance_page.dart) | [Databases](App/Features/Services/Databases.swift) |
| [redis_persistence_page](../lib/presentation/features/databases/screens/redis_persistence_page.dart) | [Databases](App/Features/Services/Databases.swift) |
| [disk_page](../lib/presentation/features/disk/screens/disk_page.dart) | [DashboardHome](App/Features/System/DashboardHome.swift) |
| [download_manager_page](../lib/presentation/features/files/screens/download_manager_page.dart) | [FileCollections](App/Features/Files/FileCollections.swift) |
| [file_editor_page](../lib/presentation/features/files/screens/file_editor_page.dart) | [FileTextEditor](App/Features/Files/FileTextEditor.swift) |
| [file_image_viewer_page](../lib/presentation/features/files/screens/file_image_viewer_page.dart) | [FilesTransfers](App/Features/Files/FilesTransfers.swift) |
| [files_page](../lib/presentation/features/files/screens/files_page.dart) | [FilesHome](App/Features/Files/FilesHome.swift) |
| [firewall_page](../lib/presentation/features/firewall/screens/firewall_page.dart) | [Firewall](App/Features/Operations/Firewall.swift) |
| [unified_firewall_page](../lib/presentation/features/firewall/screens/unified_firewall_page.dart) | [Firewall](App/Features/Operations/Firewall.swift) |
| [log_hub_page](../lib/presentation/features/log/screens/log_hub_page.dart) | [LogsToolbox](App/Features/System/LogsToolbox.swift) |
| [login_log_page](../lib/presentation/features/log/screens/login_log_page.dart) | [LogsToolbox](App/Features/System/LogsToolbox.swift) |
| [operation_log_page](../lib/presentation/features/log/screens/operation_log_page.dart) | [LogsToolbox](App/Features/System/LogsToolbox.swift) |
| [ssh_log_page](../lib/presentation/features/log/screens/ssh_log_page.dart) | [LogsToolbox](App/Features/System/LogsToolbox.swift) |
| [system_log_page](../lib/presentation/features/log/screens/system_log_page.dart) | [LogsToolbox](App/Features/System/LogsToolbox.swift) |
| [task_log_page](../lib/presentation/features/log/screens/task_log_page.dart) | [LogsToolbox](App/Features/System/LogsToolbox.swift) |
| [more_page](../lib/presentation/features/more/screens/more_page.dart) | [MonoDashApp](App/MonoDashApp.swift) / [PanelWorkspace](App/PanelWorkspace.swift) |
| [about_page](../lib/presentation/features/panel_settings/screens/about_page.dart) | [PanelExtras](App/Features/System/PanelExtras.swift) |
| [alert_page](../lib/presentation/features/panel_settings/screens/alert_page.dart) | [PanelHome](App/Features/System/PanelHome.swift) |
| [backup_account_page](../lib/presentation/features/panel_settings/screens/backup_account_page.dart) | [BackupHome](App/Features/System/BackupHome.swift) |
| [panel_page](../lib/presentation/features/panel_settings/screens/panel_page.dart) | [PanelHome](App/Features/System/PanelHome.swift) |
| [panel_settings_page](../lib/presentation/features/panel_settings/screens/panel_settings_page.dart) | [PanelHome](App/Features/System/PanelHome.swift) |
| [security_page](../lib/presentation/features/panel_settings/screens/security_page.dart) | [PanelHome](App/Features/System/PanelHome.swift) |
| [snapshot_page](../lib/presentation/features/panel_settings/screens/snapshot_page.dart) | [SnapshotHome](App/Features/System/SnapshotHome.swift) |
| [process_page](../lib/presentation/features/process/screens/process_page.dart) | [HostProcesses](App/Features/Operations/HostProcesses.swift) |
| [runtime_page](../lib/presentation/features/runtimes/screens/runtime_page.dart) | [Runtimes](App/Features/Services/Runtimes.swift) |
| [server_detail_page](../lib/presentation/features/server_detail/screens/server_detail_page.dart) | [MonoDashApp](App/MonoDashApp.swift) / [PanelWorkspace](App/PanelWorkspace.swift) |
| [open_source_licenses_page](../lib/presentation/features/servers/screens/open_source_licenses_page.dart) | [PreferencesView](App/Features/Preferences/PreferencesView.swift) |
| [premium_purchase_page](../lib/presentation/features/servers/screens/premium_purchase_page.dart) | [PreferencesView](App/Features/Preferences/PreferencesView.swift) |
| [servers_page](../lib/presentation/features/servers/screens/servers_page.dart) | [MonoDashApp](App/MonoDashApp.swift) / [PanelWorkspace](App/PanelWorkspace.swift) |
| [app_icon_settings_page](../lib/presentation/features/settings/screens/app_icon_settings_page.dart) | [PreferencesView](App/Features/Preferences/PreferencesView.swift) |
| [app_lock_settings_page](../lib/presentation/features/settings/screens/app_lock_settings_page.dart) | [PrivacyGate](App/Features/Preferences/PrivacyGate.swift) |
| [card_style_settings_page](../lib/presentation/features/settings/screens/card_style_settings_page.dart) | [PreferencesView](App/Features/Preferences/PreferencesView.swift) |
| [ssh_page](../lib/presentation/features/ssh/screens/ssh_page.dart) | [HostProcesses](App/Features/Operations/HostProcesses.swift) |
| [supervisor_page](../lib/presentation/features/supervisor/screens/supervisor_page.dart) | [Supervisor](App/Features/Operations/Supervisor.swift) |
| [clean_scan_page](../lib/presentation/features/toolbox/screens/clean_scan_page.dart) | [LogsToolbox](App/Features/System/LogsToolbox.swift) |
| [toolbox_page](../lib/presentation/features/toolbox/screens/toolbox_page.dart) | [LogsToolbox](App/Features/System/LogsToolbox.swift) |
| [website_create_proxy_page](../lib/presentation/features/websites/screens/create/website_create_proxy_page.dart) | [Websites](App/Features/Services/Websites.swift) |
| [website_create_runtime_page](../lib/presentation/features/websites/screens/create/website_create_runtime_page.dart) | [Websites](App/Features/Services/Websites.swift) |
| [website_create_static_page](../lib/presentation/features/websites/screens/create/website_create_static_page.dart) | [Websites](App/Features/Services/Websites.swift) |
| [website_create_tunnel_page](../lib/presentation/features/websites/screens/create/website_create_tunnel_page.dart) | [Websites](App/Features/Services/Websites.swift) |
| [ssl_manage_page](../lib/presentation/features/websites/screens/ssl_manage_page.dart) | [Certificates](App/Features/Services/Certificates.swift) |
| [websites_page](../lib/presentation/features/websites/screens/websites_page.dart) | [Websites](App/Features/Services/Websites.swift) |
