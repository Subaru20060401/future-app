// 💡 Gmail 連携の画面の ViewModel（Phase 5-3b）と、非同期の操作の状態（Command）。
//   Google には繋がない: 操作の窓口（GmailLink）を偽物に差し替え、ViewModel が状態をどう動かすかだけを見る。
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/app/providers.dart';
import 'package:my_counter_app/domain/gmail/mail_models.dart';
import 'package:my_counter_app/ui/core/command.dart';
import 'package:my_counter_app/ui/features/gmail/view_models/gmail_link_view_model.dart';

import '../../support/fake_gmail_link.dart';

void main() {
  late FakeGmailLink link;
  late ProviderContainer c;

  setUp(() {
    link = FakeGmailLink();
    c = ProviderContainer(retry: noAutomaticRetry, overrides: [gmailLinkProvider.overrideWithValue(link)]);
  });
  tearDown(() => c.dispose());

  GmailLinkState state() => c.read(gmailLinkViewModelProvider);
  GmailLinkViewModel vm() => c.read(gmailLinkViewModelProvider.notifier);
  // 💡 autoDispose なので、読み続けるあいだ購読しておく（画面が開いているのと同じ）
  void keepAlive() => c.listen(gmailLinkViewModelProvider, (_, _) {});
  Future<void> flush() => Future<void>.delayed(Duration.zero);

  group('CommandState', () {
    test('失敗の理由は失敗のときだけ。完了の一言は error にしない', () {
      expect(const CommandState.failed('だめ').error, 'だめ');
      expect(const CommandState.done('できた').error, isNull);
      expect(const CommandState.done('できた').message, 'できた');
      expect(CommandState.running.isRunning, isTrue);
      expect(const CommandState.failed('a'), const CommandState.failed('a'));
      expect(const CommandState.failed('a') == const CommandState.failed('b'), isFalse);
    });
  });

  test('開くと静かに戻して、実際に読めるか（isUsable）で連携中かを決める', () async {
    link
      ..usable = true
      ..email = 'someone@example.com';
    keepAlive();
    expect(state().hasAccess, isFalse); // 確かめる前は未連携
    await flush();
    expect(link.calls, ['restore']);
    expect((state().hasAccess, state().email), (true, 'someone@example.com'));
  });

  test('ログインを取り消したら理由を出し、未連携のまま', () async {
    link.connectResult = (cancelled: true, hasAccess: false);
    keepAlive();
    await flush();
    await vm().connect();
    expect(state().command, const CommandState.failed('ログインがキャンセルされました'));
    expect(state().hasAccess, isFalse);
  });

  test('ログインすると連携中になり、取り込みの一言を一度だけ出せる（完了）', () async {
    keepAlive();
    await flush();
    await vm().connect();
    expect((state().hasAccess, state().command), (true, const CommandState.done()));

    link.fetchResult = (
      ok: true,
      needsPermission: false,
      message: '',
      shortMessage: 'メールを確認しました',
      items: [mail('A', 3000, MailKind.usage), mail('A', 12000, MailKind.bank)],
    );
    await vm().fetchAll();
    expect(state().command, const CommandState.done('メールを確認しました'));
    expect([for (final r in state().results) (r.cardName, r.amount, r.kind)],
        [('A', 3000, MailKind.usage), ('A', 12000, MailKind.bank)]);
  });

  test('取り込みに失敗したら理由を出す。取れた一覧は出し、許可が無ければ未連携にする', () async {
    link.usable = true;
    keepAlive();
    await flush();
    link.fetchResult = (
      ok: false,
      needsPermission: true,
      message: 'Googleの有効期限が切れています',
      shortMessage: '',
      items: [mail('B', 500, MailKind.usage)],
    );
    await vm().fetchAll();
    expect(state().command, const CommandState.failed('Googleの有効期限が切れています'));
    expect(state().hasAccess, isFalse);
    expect(state().results.single.amount, 500);
  });

  test('例外は「取得失敗: 理由」にする', () async {
    link.usable = true;
    keepAlive();
    await flush();
    link.fetchError = StateError('通信');
    await vm().fetchAll();
    expect(state().command.error, startsWith('取得失敗: '));
    expect(state().command.isRunning, isFalse);
  });

  test('実行中はもう一度押しても走らせない', () async {
    link
      ..usable = true
      ..gate = Completer<void>()
      ..fetchResult = (ok: true, needsPermission: false, message: '', shortMessage: 'ok', items: const []);
    keepAlive();
    await flush();
    final first = vm().fetchAll();
    expect(state().command.isRunning, isTrue);
    await vm().fetchAll(); // 実行中なので何もしない
    await vm().connect();
    link.gate!.complete();
    await first;
    expect(link.calls.where((c) => c == 'fetchAll'), hasLength(1));
    expect(link.calls, isNot(contains('connect')));
    expect(state().command, const CommandState.done('ok'));
  });

  test('解除すると一覧を消し、読めるかを確かめ直す（以前は解除しても「連携中」のままだった）', () async {
    link.usable = true;
    keepAlive();
    await flush();
    link.fetchResult = (ok: true, needsPermission: false, message: '', shortMessage: 'ok', items: [mail('A', 1, MailKind.usage)]);
    await vm().fetchAll();
    expect(state().results, hasLength(1));
    await vm().disconnect();
    expect((state().hasAccess, state().email), (false, null));
    expect(state().results, isEmpty);
    expect(link.calls.last, 'disconnect');
  });

  test('取得の途中で画面を閉じたら、結果は捨てる（閉じた ViewModel に書かない）', () async {
    link
      ..usable = true
      ..gate = Completer<void>()
      ..fetchResult = (ok: true, needsPermission: false, message: '', shortMessage: 'ok', items: const []);
    final sub = c.listen(gmailLinkViewModelProvider, (_, _) {});
    await flush();
    final pending = c.read(gmailLinkViewModelProvider.notifier).fetchAll();
    sub.close(); // 画面を閉じた
    await flush();
    link.gate!.complete();
    await pending; // 例外を出さずに終わる
  });
}
