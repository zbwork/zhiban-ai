import 'community_workspace_app.dart';
import 'config/windows_app_data.dart';

Future<void> main() async {
  await prepareWindowsAppData();
  await startCommunityWorkspace();
}
