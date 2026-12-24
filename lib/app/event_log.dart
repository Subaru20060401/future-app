// 💡 動作の記録（端末ごと。家計データではない。書き出し・ドライブ同期に入らない）。Phase 7g。
//   保存・メールの確認・ドライブの同期がいつうまくいって、いつ失敗したかを後から見るため（「いつの間にか同期が止まっていた」を調べる）。
//   ・⚠️ 残すのは、種類・結果・時刻・件数・回数だけ。金額・名前・カード名・メールの中身・エラーの文は入れない（文字を渡す口を作らない）
//   ・同じ日の同じ結果は 1 行にまとめる（2 分おきの確認で、見たい失敗が流れないように）
//   ・最大 300 件・30 日。書けなくても困らないので、失敗は知らせない
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ChangeNotifier, immutable, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../domain/household/household_codec.dart' show StoredValues;
import 'providers.dart';

/// ⚠️ 名前は端末に保存しているので変えない
enum LogKind {
  startup('アプリの起動'),
  otherTab('別のタブからの引き継ぎ'),
  save('この端末への保存'),
  restore('バックアップの復元'),
  mail('メールの確認'),
  drive('ドライブの確認'),
  driveSend('ドライブへの保存'),
  driveReceive('ドライブからの取り込み');

  const LogKind(this.label);
  final String label;
}

/// ⚠️ 名前は端末に保存しているので変えない
enum LogResult {
  ok('うまくいきました'),
  recovered('元に戻りました'),
  failed('できませんでした'),
  damaged('途中で止まった保存を、元に戻せていません'),
  network('通信できませんでした'),
  auth('Google の連携の更新が必要でした'),
  busy('Google の回数の制限にかかりました'),
  incomplete('一部を取得できませんでした'),
  conflict('両方の端末で変わっていました'),
  other('できませんでした（通信・連携・回数の制限以外の理由）');

  const LogResult(this.label);
  final String label;

  bool get good => this == ok || this == recovered;
}

@immutable
class LogEntry {
  const LogEntry({required this.kind, required this.result, required this.from, required this.to, this.times = 1, this.count = 0});

  final LogKind kind;
  final LogResult result;

  /// 最初と最後の時刻（まとめた [times] 回ぶん）
  final DateTime from, to;
  final int times;

  /// 変わった・取得できなかった件数（無ければ 0）
  final int count;

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'result': result.name,
        'from': from.toIso8601String(),
        if (times > 1) ...{'to': to.toIso8601String(), 'times': times},
        if (count > 0) 'count': count,
      };

  /// 読めない・知らない種類（新しい版が書いたもの）なら null
  static LogEntry? tryParse(Object? j) {
    if (j is! Map) return null;
    final kind = LogKind.values.asNameMap()[j['kind']], result = LogResult.values.asNameMap()[j['result']];
    final from = DateTime.tryParse('${j['from']}'), to = DateTime.tryParse('${j['to']}');
    final times = j['times'], count = j['count'];
    if (kind == null || result == null || from == null) return null;
    return LogEntry(
      kind: kind,
      result: result,
      from: from,
      to: to ?? from,
      times: times is int && times > 0 ? times : 1,
      count: count is int && count > 0 ? count : 0,
    );
  }

  /// 同じ日の同じ結果で、件数の無いものだけをまとめる（件数のあるものは、いつ何件だったかを残す）
  bool _absorbs(LogKind kind, LogResult result, int count, DateTime now) =>
      this.kind == kind &&
      this.result == result &&
      this.count == 0 &&
      count == 0 &&
      !now.isBefore(to) &&
      from.year == now.year &&
      from.month == now.month &&
      from.day == now.day;

  @override
  bool operator ==(Object other) =>
      other is LogEntry &&
      other.kind == kind &&
      other.result == result &&
      other.from == from &&
      other.to == to &&
      other.times == times &&
      other.count == count;

  @override
  int get hashCode => Object.hash(kind, result, from, to, times, count);
}

/// 文字だけの一覧（新しい順。コピー・診断用）
String describeLog(List<LogEntry> entries, {int limit = EventLog.maxEntries}) {
  final day = DateFormat('yyyy-MM-dd'), time = DateFormat('HH:mm');
  return [
    for (final e in entries.reversed.take(limit))
      '${day.format(e.from)} ${time.format(e.from)}${e.times > 1 ? '〜${time.format(e.to)}（${e.times}回）' : ''} '
          '${e.kind.label}: ${e.result.label}${e.count > 0 ? '（${e.count}件）' : ''}\n',
  ].join();
}

class EventLog extends ChangeNotifier {
  /// [_put]: 端末の保存（HouseholdStore.putOwnedValue。別のタブが引き受けた後に、古い記録で上書きしない）
  EventLog(this._put, {required this._clock});

  final Future<void> Function(String key, Object value) _put;
  final DateTime Function() _clock;

  static const kKey = 'local_event_log';
  static const maxEntries = 300;
  static const keepFor = Duration(days: 30);

  List<LogEntry> _entries = const [];

  /// 古い順（まとめたものは、最初の時刻の位置）
  List<LogEntry> get entries => _entries;

  void load(StoredValues pv) {
    var read = const <LogEntry>[];
    try {
      if (jsonDecode(pv.getString(kKey) ?? '[]') case final List<dynamic> list) {
        read = [for (final e in list) ?LogEntry.tryParse(e)];
      }
    } on FormatException {
      // 読めない記録は無いのと同じ
    }
    _entries = _kept(read);
    notifyListeners();
  }

  void add(LogKind kind, LogResult result, {int count = 0}) {
    final now = _clock();
    final next = [..._entries];
    // 💡 メールとドライブは交互に確認する。まとめる相手は、その種類の最後の結果
    final i = next.lastIndexWhere((e) => e.kind == kind);
    if (i >= 0 && next[i]._absorbs(kind, result, count, now)) {
      next[i] = LogEntry(kind: kind, result: result, from: next[i].from, to: now, times: next[i].times + 1);
    } else {
      next.add(LogEntry(kind: kind, result: result, from: now, to: now, count: count));
    }
    _entries = _kept(next);
    notifyListeners();
    _write();
  }

  void clear() {
    _entries = const [];
    notifyListeners();
    _write();
  }

  @visibleForTesting
  void debugReplace(List<LogEntry> v) {
    _entries = v;
    notifyListeners();
  }

  List<LogEntry> _kept(List<LogEntry> all) {
    final oldest = _clock().subtract(keepFor);
    final fresh = [for (final e in all) if (!e.to.isBefore(oldest)) e];
    return List.unmodifiable(fresh.skip(fresh.length > maxEntries ? fresh.length - maxEntries : 0));
  }

  void _write() => unawaited(_put(kKey, jsonEncode([for (final e in _entries) e.toJson()])).catchError((_) {}));
}

final eventLogProvider = NotifierProvider<EventLogNotifier, List<LogEntry>>(EventLogNotifier.new);

class EventLogNotifier extends Notifier<List<LogEntry>> {
  @override
  List<LogEntry> build() {
    final log = ref.watch(householdSessionProvider).eventLog;
    void onChange() => state = log.entries;
    log.addListener(onChange);
    ref.onDispose(() => log.removeListener(onChange));
    return log.entries;
  }

  void clear() => ref.read(householdSessionProvider).eventLog.clear();
}
