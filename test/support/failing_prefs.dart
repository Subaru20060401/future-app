// 💡 保存（SharedPreferences）の失敗を再現するためのストア。
//   failAfter 回の書き込みが成功した後、次の書き込みから失敗する（保存の途中で止まる状況）。
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class FailingPrefsStore extends InMemorySharedPreferencesStore {
  FailingPrefsStore(Map<String, Object> data) : super.withData(data);
  int? failAfter; // null = 失敗しない
  int writes = 0;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (failAfter != null && writes >= failAfter!) {
      throw StateError('保存に失敗（テスト）: $key');
    }
    writes++;
    return super.setValue(valueType, key, value);
  }
}

/// 今の保存内容を引き継いだ、失敗させられるストアに差し替える
Future<FailingPrefsStore> useFailingStore() async {
  final current = await SharedPreferencesStorePlatform.instance.getAll();
  final store = FailingPrefsStore(current);
  SharedPreferencesStorePlatform.instance = store;
  return store;
}

/// 書き込み・削除の順を記録し、指定した回から失敗・false を返せるストア（保存の仕組みの単体テスト用）
class CountingPrefsStore extends InMemorySharedPreferencesStore {
  CountingPrefsStore(super.data) : super.withData();
  final keys = <String>[]; // 書いたキー（削除は '-' を付ける）
  int? failFrom; // keys がこの数になったら、以降の書き込み・削除を失敗させる
  Set<String> falseOnSet = {}; // このキーの保存は false を返す

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (failFrom != null && keys.length >= failFrom!) throw StateError('保存に失敗（テスト）: $key');
    if (falseOnSet.contains(key)) return false;
    keys.add(key);
    return super.setValue(valueType, key, value);
  }

  @override
  Future<bool> remove(String key) async {
    if (failFrom != null && keys.length >= failFrom!) throw StateError('削除に失敗（テスト）: $key');
    keys.add('-$key');
    return super.remove(key);
  }
}

/// [data]（キーは `flutter.` を付けない）を入れた CountingPrefsStore に差し替える（再起動と同じくキャッシュも捨てる）
Future<CountingPrefsStore> useCountingStore([Map<String, Object> data = const {}]) async {
  final s = CountingPrefsStore({for (final e in data.entries) 'flutter.${e.key}': e.value});
  SharedPreferencesStorePlatform.instance = s;
  SharedPreferences.resetStatic();
  return s;
}
