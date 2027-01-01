// 💡 Gmail 連携の画面（設定 → Gmail連携）の ViewModel（Phase 5-3b）。ログイン・解除と、過去 2 年分の取り込み。
//   ・操作は通信なので Command（実行中・失敗・完了）で状態を持つ（lib/ui/core/command.dart）。実行中は次の操作を受け付けない
//   ・取り込みは普段の更新と同じ経路（GmailLink.fetchAll → syncGmail）。取りこぼしがあれば反映しない（syncGmail の決まり）
//   ・連携しているかは実際に API を叩けるか（isUsable）で決める。⚠️ 解除のあとも確かめ直す
//     （以前の画面は解除しても「連携中」のまま出ていた。解除で保存したトークンは消える）
//   ・画面を閉じたら捨てる（autoDispose）。通信の途中で閉じたら、結果は捨てる（取り込み自体は続き、家計データには反映される）
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/gmail_link.dart';
import '../../../../app/providers.dart';
import '../../../../domain/gmail/mail_models.dart';
import '../../../core/command.dart';

/// 取り込んだメールの 1 行（値だけを写す）
@immutable
class MailResultRow {
  const MailResultRow({
    required this.kind,
    required this.cardName,
    required this.amount,
    required this.date,
    required this.snippet,
  });

  factory MailResultRow.of(ParsedPayment p) =>
      MailResultRow(kind: p.kind, cardName: p.cardName, amount: p.amount, date: p.date, snippet: p.snippet);

  final MailKind kind;
  final String cardName;
  final int amount;
  final DateTime date;
  final String snippet;

  @override
  bool operator ==(Object other) =>
      other is MailResultRow &&
      other.kind == kind &&
      other.cardName == cardName &&
      other.amount == amount &&
      other.date == date &&
      other.snippet == snippet;

  @override
  int get hashCode => Object.hash(kind, cardName, amount, date, snippet);
}

@immutable
class GmailLinkState {
  const GmailLinkState({
    required this.hasAccess,
    required this.email,
    required this.command,
    required this.results,
  });

  /// 実際に Gmail を読めるか（isUsable）
  final bool hasAccess;

  /// 連携しているアカウントの表示（無ければ null）
  final String? email;

  /// ログイン・解除・取り込みの状態（実行中・失敗・完了）
  final CommandState command;

  /// 取り込んだメール（この画面で取得したぶんだけ）
  final List<MailResultRow> results;

  GmailLinkState copyWith({bool? hasAccess, String? email, CommandState? command, List<MailResultRow>? results}) =>
      GmailLinkState(
        hasAccess: hasAccess ?? this.hasAccess,
        email: email ?? this.email,
        command: command ?? this.command,
        results: results ?? this.results,
      );

  @override
  bool operator ==(Object other) =>
      other is GmailLinkState &&
      other.hasAccess == hasAccess &&
      other.email == email &&
      other.command == command &&
      listEquals(other.results, results);

  @override
  int get hashCode => Object.hash(hasAccess, email, command, Object.hashAll(results));
}

final gmailLinkViewModelProvider =
    NotifierProvider.autoDispose<GmailLinkViewModel, GmailLinkState>(GmailLinkViewModel.new);

class GmailLinkViewModel extends Notifier<GmailLinkState> {
  GmailLink get _link => ref.read(gmailLinkProvider);

  @override
  GmailLinkState build() {
    final link = ref.watch(gmailLinkProvider);
    // 💡 開いたときに静かに戻して確かめる（保存したトークンで叩けるなら連携中。iOS は currentUser が立たない）
    Future.microtask(_restore);
    return GmailLinkState(hasAccess: false, email: link.displayEmail, command: CommandState.idle, results: const []);
  }

  Future<void> _restore() async {
    if (!ref.mounted) return; // 開いてすぐ閉じた
    final ok = await _link.restore();
    if (!ref.mounted) return;
    state = state.copyWith(hasAccess: ok, email: _link.displayEmail);
  }

  /// Google でログインする。取り消したら理由を出す
  Future<void> connect() => _run(() async {
        final r = await _link.connect();
        if (!ref.mounted) return null;
        if (r.cancelled) return const CommandState.failed('ログインがキャンセルされました');
        state = state.copyWith(hasAccess: r.hasAccess, email: _link.displayEmail);
        return const CommandState.done();
      }, failure: 'ログイン失敗');

  /// 連携を解除する。取り込んだ一覧も消し、読めるかを確かめ直す
  Future<void> disconnect() => _run(() async {
        await _link.disconnect();
        final ok = await _link.isUsable();
        if (!ref.mounted) return null;
        state = GmailLinkState(hasAccess: ok, email: _link.displayEmail, command: state.command, results: const []);
        return const CommandState.done();
      }, failure: '解除に失敗');

  /// 過去 2 年分のカード利用メールを取り込む。うまくいけば一言、だめなら理由を出す（取れた一覧は出す）
  Future<void> fetchAll() => _run(() async {
        state = state.copyWith(results: const []);
        final r = await _link.fetchAll();
        if (!ref.mounted) return null;
        state = state.copyWith(
          hasAccess: !r.needsPermission,
          results: [for (final p in r.items) MailResultRow.of(p)],
        );
        return r.ok ? CommandState.done(r.shortMessage) : CommandState.failed(r.message);
      }, failure: '取得失敗');

  /// 実行中なら何もしない。終わったら結果の状態にする（例外は「[failure]: 理由」にする）
  Future<void> _run(Future<CommandState?> Function() action, {required String failure}) async {
    if (state.command.isRunning) return;
    state = state.copyWith(command: CommandState.running);
    CommandState? end;
    try {
      end = await action();
    } catch (e) {
      end = CommandState.failed('$failure: $e');
    }
    if (!ref.mounted) return;
    state = state.copyWith(command: end ?? CommandState.idle);
  }
}
