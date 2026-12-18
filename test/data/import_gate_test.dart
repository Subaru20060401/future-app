// 💡 取り込みの鍵と世代（lib/data/stores/import_gate.dart）を AppState を通さずに試す（Phase 4-4）。
//   AppState を通した試験（画面の覆い・保存の安全網・ドライブ）は import_lock_test にある。
import 'package:flutter_test/flutter_test.dart';
import 'package:my_counter_app/data/stores/import_gate.dart';

void main() {
  test('鍵を持っている間は変更を断り、二重の取り込みも断る', () {
    final gate = ImportGate();
    expect(gate.locked, isFalse);
    gate.ensureEditable(); // 鍵が無ければ何もしない
    final lock = gate.acquire('ドライブから取り込んでいます');
    expect(gate.locked, isTrue);
    expect(gate.label, 'ドライブから取り込んでいます');
    expect(gate.holds(lock), isTrue);
    expect(gate.ensureEditable, throwsA(isA<DataLockedException>()));
    expect(() => gate.acquire('2 回目'),
        throwsA(isA<DataLockedException>().having((e) => e.label, 'label', 'ドライブから取り込んでいます')));
    expect(gate.release(lock), isTrue);
    expect(gate.locked, isFalse);
    expect(gate.holds(lock), isFalse);
  });

  test('世代は鍵の取得と解放で 1 つずつ増える（自動の処理は中身の置き換わりを知る）', () {
    final gate = ImportGate();
    expect(gate.generation, 0);
    final lock = gate.acquire('a');
    expect(gate.generation, 1);
    gate.release(lock);
    expect(gate.generation, 2);
  });

  test('古い鍵・二度目の解放は何もしない（新しい取り込みの鍵を外さない）', () {
    final gate = ImportGate();
    final l1 = gate.acquire('1 回目');
    expect(gate.release(l1), isTrue);
    final l2 = gate.acquire('2 回目');
    expect(gate.release(l1), isFalse);
    expect(gate.holds(l2), isTrue);
    expect(gate.generation, 3);
  });

  test('自動の処理は、取り込みが終わるまで待ってから行う（続けて次の取り込みが始まっても待つ）', () async {
    final gate = ImportGate();
    final l1 = gate.acquire('1 回目');
    var ran = 0;
    final pending = gate.runWhenEditable(() => ++ran);
    await Future<void>.delayed(Duration.zero);
    expect(ran, 0);
    gate.release(l1);
    final l2 = gate.acquire('2 回目'); // 待っていた処理が動く前に始まる
    await Future<void>.delayed(Duration.zero);
    expect(ran, 0);
    gate.release(l2);
    expect(await pending, 1);
  });

  test('取り込み中でなければ、自動の処理はすぐに行う', () async {
    final gate = ImportGate();
    expect(await gate.runWhenEditable(() => 'done'), 'done');
  });
}
