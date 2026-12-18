// 💡 Gmail 連携の画面のテスト用の偽物（Google には繋がない）。lib/app/gmail_link.dart の GmailLink を差し替える
import 'dart:async';

import 'package:my_counter_app/app/gmail_link.dart';
import 'package:my_counter_app/domain/gmail/mail_models.dart';

/// 偽物の Gmail 連携。返す値と、呼ばれた順を記録する。[gate] を渡すと取得がそこで待つ（実行中を見るため）
class FakeGmailLink implements GmailLink {
  bool usable = false;
  String? email;
  GmailConnectOutcome connectResult = (cancelled: false, hasAccess: true);
  GmailFetchOutcome? fetchResult;
  Object? fetchError;
  Completer<void>? gate;
  final calls = <String>[];

  @override
  String? get displayEmail => email;

  @override
  Future<bool> restore() async {
    calls.add('restore');
    return usable;
  }

  @override
  Future<bool> isUsable() async => usable;

  @override
  Future<GmailConnectOutcome> connect() async {
    calls.add('connect');
    if (!connectResult.cancelled) {
      usable = connectResult.hasAccess;
      email = 'someone@example.com';
    }
    return connectResult;
  }

  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
    usable = false;
    email = null;
  }

  @override
  Future<GmailFetchOutcome> fetchAll() async {
    calls.add('fetchAll');
    if (gate != null) await gate!.future;
    if (fetchError != null) throw fetchError!;
    return fetchResult!;
  }
}

ParsedPayment mail(String card, int amount, MailKind kind) => ParsedPayment(
      cardName: card,
      amount: amount,
      date: DateTime(2026, 12, 5),
      snippet: '$card のご利用',
      kind: kind,
      sourceId: 'm-$card-$amount',
    );

