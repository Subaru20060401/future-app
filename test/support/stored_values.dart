import 'package:my_counter_app/app/event_log.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// 端末に保存している全部の値。
/// 💡 動作の記録（種類・結果・時刻だけ。lib/app/event_log.dart）は、断ったこと・失敗したことも残すのが役目なので除く。
///   「何も変わらない」を確かめるのは、それ以外の全部
Future<Map<String, Object>> storedValues() async =>
    {...await SharedPreferencesStorePlatform.instance.getAll()}..remove('flutter.${EventLog.kKey}');
