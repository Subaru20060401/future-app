// 💡 ドライブの端末間同期で「どちらが変わったか」を決める規則（Phase 6b。設計 docs/architecture-plan.md §15 S3）。
//   以前は各端末の時計が付けた時刻で比べていたので、時計が遅れている端末の変更に気づかず上書きした（docs/phase6-risks.md P1）。
//   時刻と端末名は表示にだけ使い、判定は次の 3 つで行う。
//   ・版の ID: ドライブが付ける。前にそろえた版と同じなら、向こうは変わっていない（中身を落とさなくてよい）
//   ・系譜: ファイルの中に「どの端末の何回目の保存までを見たうえで書いたか」を持つ。自分の知っている保存を見ていない版は、
//     途中の変更を上書きしている（黙って取り込まない）
//   ・中身のハッシュ: そろえたときの中身と違えば、この端末に送っていない変更がある
import 'dart:math';

/// ドライブの 1 つの版が、どの端末の何回目の保存までを見たうえで書かれたか
class DriveLineage {
  DriveLineage({required this.writer, required this.seq, required Map<String, int> seen}) : seen = Map.unmodifiable(seen);

  /// 書いた端末（ブラウザ）の乱数の ID。⚠️ 端末の名前ではない（個人情報を入れない）
  final String writer;

  /// その端末の何回目の保存か
  final int seq;

  /// 見たうえで書いた、各端末の最後の保存の番号（書いた端末自身の [seq] も入る）
  final Map<String, int> seen;

  /// [known]（別の端末が知っている保存）を全部見たうえで書かれたか
  bool covers(Map<String, int> known) => known.entries.every((e) => (seen[e.key] ?? 0) >= e.value);

  Map<String, Object> toJson() => {'writer': writer, 'seq': seq, 'seen': seen};

  /// 読めない・無い（以前の版のアプリが書いた）なら null
  static DriveLineage? tryParse(Object? raw) {
    if (raw case {'writer': final String writer, 'seq': final num seq, 'seen': final Map seen}
        when writer.isNotEmpty && seq >= 1 && seen.values.every((v) => v is num)) {
      return DriveLineage(
        writer: writer,
        seq: seq.toInt(),
        seen: {for (final e in seen.entries) '${e.key}': (e.value as num).toInt()},
      );
    }
    return null;
  }
}

/// 1 つの版の印（どの端末の何回目の保存か）。この印を [DriveLineage.covers] する版は、その版を見たうえで書かれている。
/// 系譜の無い版（以前の版のアプリが書いた）は、番号の代わりにドライブの版の ID [revision] で区別する
Map<String, int> markOf(DriveLineage? lineage, String revision) =>
    lineage == null ? {'rev:$revision': 1} : {lineage.writer: lineage.seq};

/// [known] を見た端末が、[lineage] の版（ドライブの版の ID は [revision]）も見た後に、見たことになる保存
Map<String, int> seenAfter(Map<String, int> known, DriveLineage? lineage, String revision) =>
    mergeSeen(known, {...?lineage?.seen, ...markOf(lineage, revision)});

/// [a] と [b] のどちらかが見た保存（番号は大きい方）
Map<String, int> mergeSeen(Map<String, int> a, Map<String, int> b) =>
    {...a, for (final e in b.entries) e.key: max(e.value, a[e.key] ?? 0)};

/// ドライブとそろえた記録（端末ごと。家計データではない。書き出し・ドライブに入れない）
class DriveBase {
  const DriveBase({
    required this.writer,
    this.seq = 0,
    this.fileId,
    this.revision,
    this.seen = const {},
    this.mark = const {},
    this.hash,
    this.sending,
    this.unverifiedAfter,
    this.overwritten,
    this.settledFiles = const {},
  });

  /// この端末（ブラウザ）の ID
  final String writer;

  /// この端末が最後に使った保存の番号（送れたか分からなかったものも含む。同じ番号を 2 回使わない）
  final int seq;

  /// 最後にそろえたファイルと版。まだそろえていない（以前の版のアプリの記録しかない）なら null
  final String? fileId;
  final String? revision;

  /// この端末がいままでに見た、各端末の保存（書くときに系譜へ入れる）
  final Map<String, int> seen;

  /// 最後にそろえた版の印（[markOf]）。ドライブの新しい版がこれを見たうえで書かれていれば、確認なしに取り込んでよい。
  /// ⚠️ [seen] の全部を求めない。以前の版のアプリを通ると系譜が途切れ、間の保存を知らない端末が書いた版まで
  ///   「途中の変更を見ていない」になり、何も変えていない端末にまで、どちらを残すかを聞いてしまう
  final Map<String, int> mark;

  /// そろえたときの、この端末の中身のハッシュ。null なら分からない（以前の記録）、空なら必ず「変わっている」とみなす
  final String? hash;

  /// 送ったが、結果を受け取れていない保存
  final DriveSending? sending;

  /// 書いた後の確認（間に別の端末の保存が挟まっていないか）がまだの版の、1 つ前にあるはずの版。
  /// 確認が済んでいれば null。新しく作ったファイルなら空の文字列
  final String? unverifiedAfter;

  /// 気づかずに上書きした別の端末の版（どちらを残すか選ぶまで覚えておく）
  final DriveRevisionRef? overwritten;

  /// 同じ名前の別のファイル（2 台が同時に作った）のうち、もう選び終わったもの（ファイル → 版）
  final Map<String, String> settledFiles;

  DriveBase copyWith({
    int? seq,
    String? fileId,
    String? revision,
    Map<String, int>? seen,
    Map<String, int>? mark,
    String? Function()? hash,
    DriveSending? Function()? sending,
    String? Function()? unverifiedAfter,
    DriveRevisionRef? Function()? overwritten,
    Map<String, String>? settledFiles,
  }) =>
      DriveBase(
        writer: writer,
        seq: seq ?? this.seq,
        fileId: fileId ?? this.fileId,
        revision: revision ?? this.revision,
        seen: seen ?? this.seen,
        mark: mark ?? this.mark,
        hash: hash == null ? this.hash : hash(),
        sending: sending == null ? this.sending : sending(),
        unverifiedAfter: unverifiedAfter == null ? this.unverifiedAfter : unverifiedAfter(),
        overwritten: overwritten == null ? this.overwritten : overwritten(),
        settledFiles: settledFiles ?? this.settledFiles,
      );

  Map<String, Object?> toJson() => {
        'writer': writer,
        'seq': seq,
        'fileId': fileId,
        'revision': revision,
        'seen': seen,
        'mark': mark,
        'hash': hash,
        'sending': sending?.toJson(),
        'unverifiedAfter': unverifiedAfter,
        'overwritten': overwritten?.toJson(),
        'settledFiles': settledFiles,
      };

  /// 読めなければ null（そろえた記録が無いのと同じ。⚠️ 例外にしない。家計データではないので、起動を止めない）
  static DriveBase? tryParse(Object? raw) {
    try {
      final m = raw as Map;
      return DriveBase(
        writer: m['writer'] as String,
        seq: (m['seq'] as num).toInt(),
        fileId: m['fileId'] as String?,
        revision: m['revision'] as String?,
        seen: {for (final e in (m['seen'] as Map).entries) '${e.key}': (e.value as num).toInt()},
        mark: {for (final e in (m['mark'] as Map).entries) '${e.key}': (e.value as num).toInt()},
        hash: m['hash'] as String?,
        sending: m['sending'] == null ? null : DriveSending.fromJson(m['sending'] as Map),
        unverifiedAfter: m['unverifiedAfter'] as String?,
        overwritten: m['overwritten'] == null ? null : DriveRevisionRef.fromJson(m['overwritten'] as Map),
        settledFiles: {for (final e in (m['settledFiles'] as Map).entries) '${e.key}': e.value as String},
      );
    } catch (_) {
      return null;
    }
  }
}

/// 送っている保存（番号・送った中身のハッシュ・送った中身の変更時刻・元にした版）
class DriveSending {
  const DriveSending({required this.seq, required this.hash, required this.localAt, required this.after});
  final int seq;
  final String hash;
  final DateTime localAt;

  /// 元にした版（新しく作るファイルなら空）。書けていたと分かったときに、書いた後の確認をするため
  final String after;

  Map<String, Object> toJson() => {'seq': seq, 'hash': hash, 'localAt': localAt.toIso8601String(), 'after': after};
  factory DriveSending.fromJson(Map m) =>
      DriveSending(
        seq: (m['seq'] as num).toInt(),
        hash: m['hash'] as String,
        localAt: DateTime.parse(m['localAt'] as String),
        after: m['after'] as String,
      );
}

/// ドライブのファイルの 1 つの版
class DriveRevisionRef {
  const DriveRevisionRef({required this.fileId, required this.revision});
  final String fileId;
  final String revision;

  Map<String, Object> toJson() => {'fileId': fileId, 'revision': revision};
  factory DriveRevisionRef.fromJson(Map m) =>
      DriveRevisionRef(fileId: m['fileId'] as String, revision: m['revision'] as String);

  @override
  bool operator ==(Object other) => other is DriveRevisionRef && other.fileId == fileId && other.revision == revision;
  @override
  int get hashCode => Object.hash(fileId, revision);
}
