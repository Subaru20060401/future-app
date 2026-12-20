// 💡 端末の通知（端末アプリ版だけ。Web 版の通知は Google カレンダーの通知で届く）の窓口（Phase 5-6c）。
//   ・ViewModel はこの抽象だけを見る（テストでは偽物に差し替える。画面から NotificationService を直接呼ばない）
//   中身は NotificationService（lib/notification_service.dart）。並べ直しは家計データの正本を渡す（読むだけ）
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/stores/household_store.dart';
import '../notification_service.dart';
import 'providers.dart';

abstract interface class DeviceNotifications {
  /// 通知の許可を求める。許可されたら、支払い・やることの通知を並べ直す。許可されたかを返す
  Future<bool> requestPermission();

  /// 今月末の見込みが足りないことを、今すぐ通知で知らせる
  Future<void> notifyShortage(int balance);
}

class LocalDeviceNotifications implements DeviceNotifications {
  LocalDeviceNotifications(this._store);

  final HouseholdStore _store;

  @override
  Future<bool> requestPermission() async {
    final granted = await NotificationService.instance.requestPermission();
    if (granted) await NotificationService.instance.rescheduleAll(_store.state);
    return granted;
  }

  @override
  Future<void> notifyShortage(int balance) => NotificationService.instance.notifyShortage(balance);
}

final deviceNotificationsProvider =
    Provider<DeviceNotifications>((ref) => LocalDeviceNotifications(ref.watch(householdStoreProvider)));
