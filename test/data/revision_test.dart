// 💡 家計データのリビジョン（Phase 4-6a）。予想の使い回し・ドライブの自動保存の予約（Phase 5・6）は
//   「中身が変わったか」をこれで知る。画面だけの通知（保存の状態など）で増えると自動保存が空回りし、
//   変わったのに増えないと変更がドライブへ上がらない。AppState を通した入口ごとに確かめる。
import 'package:flutter_test/flutter_test.dart';

import '../support/test_app.dart';

void main() {
  test('読み込みを終えたら増える（空の状態から読んだ中身に変わった）', () async {
    final app = await fixedApp(kTestNow);
    expect(app.revision, greaterThan(0));
  });

  test('保存する公開メソッドで変えたら増える。何も変わらない操作では増えない', () async {
    final app = await fixedApp(kTestNow);
    final r0 = app.revision;
    app.updateBalance(10000);
    final r1 = app.revision;
    expect(r1, greaterThan(r0));
    app.markGmailSynced(); // 初回 → 済みにする（変わる）
    final r2 = app.revision;
    expect(r2, greaterThan(r1));
    app.markGmailSynced(); // もう済み（変わらない）
    expect(app.revision, r2);
    await settle();
  });

  test('保存のやり直しでは増えない（中身は同じ）', () async {
    final app = await fixedApp(kTestNow);
    final r0 = app.revision;
    expect(await app.retryStorage(), isTrue);
    expect(app.revision, r0);
  });

  test('取り込み（置き換え）で増える', () async {
    final app = await fixedApp(kTestNow);
    app.updateBalance(10000);
    await settle();
    final text = app.exportJson();
    final r0 = app.revision;
    await app.importJson(text);
    expect(app.revision, greaterThan(r0));
  });
}
