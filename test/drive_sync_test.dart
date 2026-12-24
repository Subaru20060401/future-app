// Googleドライブ同期の「どちらが変わったか」の判定のテスト。
// 誤ると片方の変更が黙って消えるので、組み合わせを全部固める。
// 💡 Phase 6b から、版の ID・系譜・中身のハッシュで決める（端末をまたぐ動きは test/drive_lineage_test.dart）
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/sync/drive_sync.dart';

void main() {
  test('判定: 向こうだけ変わったら取り込み、こちらだけなら保存、両方・見ていない版なら選んでもらう', () {
    DriveSyncState at(bool remote, bool sawUs, bool local) =>
        decideByChange(remoteChanged: remote, remoteSawUs: sawUs, localChanged: local);
    // 向こうは変わっていない
    expect(at(false, true, false), DriveSyncState.upToDate);
    expect(at(false, true, true), DriveSyncState.localNewer);
    // 向こうだけ変わった
    expect(at(true, true, false), DriveSyncState.remoteNewer);
    // ⚠️ 両方変わった（勝手に消さない）
    expect(at(true, true, true), DriveSyncState.conflict);
    // ⚠️ 向こうが、この端末の知っている保存を見ずに書いた（この端末に変更が無くても、途中の変更が消えている）
    expect(at(true, false, false), DriveSyncState.conflict);
    expect(at(true, false, true), DriveSyncState.conflict);
  });

  test('時刻での判定（以前の版のアプリの記録しか無い端末）: そろえた後の変更だけを、変わったとみなす', () {
    final t0 = DateTime(2026, 9, 6, 10), t1 = DateTime(2026, 9, 6, 11);
    expect(changedByTime(dataUpdatedAt: null, syncedAt: null), isFalse); // 何も変えていない新しい端末
    expect(changedByTime(dataUpdatedAt: t0, syncedAt: null), isTrue); // 一度もそろえていない
    expect(changedByTime(dataUpdatedAt: t1, syncedAt: t0), isTrue);
    expect(changedByTime(dataUpdatedAt: t0, syncedAt: t0), isFalse); // 境目: 同じ時刻は変更ではない
    expect(changedByTime(dataUpdatedAt: t0, syncedAt: t1), isFalse);
  });
}
