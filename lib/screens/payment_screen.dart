import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../app_state.dart';
import '../card_styles.dart';
import '../widgets/gmail_refresh_button.dart';
import '../widgets/swipe_to_delete.dart';
import '../ui/features/trash/widgets/trash_screen.dart';
import '../widgets/app_sheet.dart';
import '../widgets/payment_row.dart';
import '../money_format.dart';
import '../ui/tokens.dart';
import '../widgets/billing_link_sheet.dart';
import '../widgets/month_picker_field.dart';
import '../ui/card_icon.dart';

class PaymentScreen extends StatefulWidget {
  const PaymentScreen({super.key});

  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

// 支払い一覧の並べ替え
enum _SortMode { dateAsc, dateDesc, amountAsc, amountDesc }

// ⚠️ タブはここで1か所だけ定義する。以前は TabController の数(4)とタブ・中身の数(5)が
//   別々に書かれていて食い違い、ATM のタブに正しく届かなかった。
const List<String> _paymentTabs = ['カード', '分割', '定期', 'ローン', 'ATM'];

class _PaymentScreenState extends State<PaymentScreen> with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: _paymentTabs.length, vsync: this);
  String? _filterCard; // カード絞り込み（nullは全件）
  // 💡 初期は今月。「今日」は AppState の時計から（テストで時刻を固定するため）
  late DateTime _filterMonth = _monthOf(context.read<AppState>().clockNow());
  static DateTime _monthOf(DateTime d) => DateTime(d.year, d.month);
  // 💡 カード明細は最初から日付が新しい順（最近の利用を上に）。古い順・金額順へは手で切り替えられる
  _SortMode _sortMode = _SortMode.dateDesc; // 並べ替え
  bool _showBank = false; // 銀行確定(過去)を表示するか（既定は非表示）
  String _search = ''; // 文字・金額での検索
  final _searchCtrl = TextEditingController();

  // 検索語に一致するか（カード名・利用先・金額のいずれか）
  bool _matchesSearch(Payment p) {
    final q = _search.trim();
    if (q.isEmpty) return true;
    final lower = q.toLowerCase();
    if (p.cardName.toLowerCase().contains(lower)) return true;
    if (p.note.toLowerCase().contains(lower)) return true;
    // 数字だけなら金額の部分一致でも探せる（例: 3000 / 300）
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isNotEmpty && p.amount.toString().contains(digits)) return true;
    return false;
  }

  @override
  void dispose() {
    _tab.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('支払い管理'),
        actions: [
          IconButton(
            tooltip: 'メールの請求名を確認',
            icon: Badge(
              isLabelVisible: appState.unregisteredCardNames.isNotEmpty,
              child: const Icon(Icons.link),
            ),
            onPressed: () => showBillingLinkSheet(context),
          ),
          IconButton(
            tooltip: '削除した金額（ゴミ箱）',
            icon: Badge(
              isLabelVisible: appState.trashedPayments.isNotEmpty,
              label: Text('${appState.trashedPayments.length}'),
              child: const Icon(Icons.delete_outline),
            ),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TrashScreen()),
            ),
          ),
          const GmailRefreshButton(),
        ],
        bottom: TabBar(
          controller: _tab,
          isScrollable: true,
          tabs: [for (final t in _paymentTabs) Tab(text: t)],
        ),
      ),
      // 💡 単一Scaffold・単一FAB。各タブはリスト表示のみ（入れ子Scaffoldを廃止）
      body: TabBarView(
        controller: _tab,
        children: [
          _cardList(appState),
          _installmentList(appState),
          _subscriptionList(appState),
          _loanList(appState),
          _withdrawalList(appState),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: Colors.pink,
        onPressed: () => _onAdd(appState),
        child: const Icon(Icons.add, color: Colors.white),
      ),
    );
  }

  // 現在のタブに応じて追加ダイアログを出し分け
  void _onAdd(AppState appState) {
    switch (_tab.index) {
      case 0:
        _addCard(appState);
      case 1:
        _addInstallment(appState);
      case 2:
        _addSubscription(appState);
      case 3:
        _addLoan(appState);
      case 4:
        _addWithdrawal(appState);
    }
  }


  // ───────────────────────── ローン ─────────────────────────
  // 💡 分割払いとの違いは「口座から直接引かれる」こと。返済日も個別。
  //   奨学金のように返済開始が先のものもあるので、開始年月を持つ。
  Widget _loanList(AppState appState) {
    final now = appState.clockNow();
    final loans = appState.loans;
    if (loans.isEmpty) {
      return _empty('ローンはありません\n奨学金や車のローンを登録できます');
    }
    return ListView(
      children: loans.map((l) {
        final left = l.remainingCountAt(now);
        final started = !DateTime(now.year, now.month).isBefore(l.startMonth);
        return SwipeToDelete(
          itemKey: ValueKey('loan_${l.id}'),
          onDelete: () => appState.removeLoan(l.id),
          child: Card(
            child: ListTile(
              leading: const Icon(Icons.account_balance, color: Colors.indigo),
              title: Text(l.name),
              subtitle: Text(
                started
                    ? '毎月${l.payDay}日 ・ 残り$left回 ・ ${l.isFromAccount ? '口座から' : l.method}\n'
                        '完済予定 ${l.finishMonth.year}年${l.finishMonth.month}月'
                    : '${l.startMonth.year}年${l.startMonth.month}月から返済開始\n'
                        '全${l.totalCount}回 ・ ${l.isFromAccount ? '口座から' : l.method}',
                style: const TextStyle(fontSize: 12),
              ),
              isThreeLine: true,
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(yen(l.amountIn(DateTime(now.year, now.month))),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, color: Colors.indigo)),
                  Text('残債 ¥${yenNum(l.remainingAmountAt(now))}',
                      style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
                  if (l.hasDownPayment)
                    Text('頭金 ¥${yenNum(l.downPayment)}',
                        style: const TextStyle(fontSize: 12, color: Colors.indigo)),
                ],
              ),
              onTap: () => _editLoan(appState, l),
            ),
          ),
        );
      }).toList(),
    );
  }

  void _addLoan(AppState appState) => _loanDialog(appState, null);

  void _editLoan(AppState appState, Loan loan) => _loanDialog(appState, loan);

  void _loanDialog(AppState appState, Loan? edit) {
    final nameCtrl = TextEditingController(text: edit?.name ?? '');
    final principalCtrl =
        TextEditingController(text: edit == null ? '' : edit.principal.toString());
    final countCtrl =
        TextEditingController(text: (edit?.totalCount ?? 120).toString());
    final rateCtrl =
        TextEditingController(text: (edit?.interestRate ?? 0).toStringAsFixed(1));
    final dayCtrl = TextEditingController(text: (edit?.payDay ?? 27).toString());
    final monthlyCtrl = TextEditingController(
        text: (edit?.monthlyOverride ?? 0) > 0 ? '${edit!.monthlyOverride}' : '');
    // 💡 ショッピングクレジットは初回だけ金額が違うことが多い
    final firstCtrl = TextEditingController(
        text: (edit?.firstPaymentAmount ?? 0) > 0 ? '${edit!.firstPaymentAmount}' : '');
    var start = edit?.startMonth ?? _monthOf(appState.clockNow());
    var method = edit?.method ?? '';
    final downCtrl = TextEditingController(
        text: (edit?.downPayment ?? 0) > 0 ? '${edit!.downPayment}' : '');
    DateTime? downDate = edit?.downPaymentDate;
    var downMethod = edit?.downPaymentMethod ?? '';

    final cards = appState.cardChoices
        .where((c) => c != AppState.kOtherCard)
        .toList();

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          final principal = int.tryParse(principalCtrl.text) ?? 0;
          final count = int.tryParse(countCtrl.text) ?? 0;
          final rate = double.tryParse(rateCtrl.text) ?? 0;
          final override = int.tryParse(monthlyCtrl.text) ?? 0;
          final first = int.tryParse(firstCtrl.text) ?? 0;
          // 💡 見せる額も、保存後に予想で使う計算（Loan）そのものから出す。
          // ⚠️ 以前はこの画面が同じ計算を自前で持っていて、端数の丸め方が違った
          //   （画面は最後に1回、Loan は手数料込みの総額を先に丸める）。
          //   元金100円・年利3%・3回・初回2円で、画面は 49円×2、保存後は 50円×2 になっていた。
          final preview = Loan(
            id: '',
            name: '',
            principal: principal,
            totalCount: count,
            startMonth: start,
            interestRate: rate,
            monthlyOverride: override,
            firstPaymentAmount: first,
            downPayment: int.tryParse(downCtrl.text) ?? 0,
          );
          final monthly = count > 0 ? preview.monthlyAmount : 0;
          final valid = nameCtrl.text.trim().isNotEmpty && count > 0;

          return AlertDialog(
            title: Text(edit == null ? 'ローンを追加' : 'ローンを編集'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                        labelText: '名前', hintText: '例: 奨学金、車のローン'),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  TextField(
                    controller: principalCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '借入総額(円)'),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  TextField(
                    controller: countCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '返済回数（月）'),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  TextField(
                    controller: rateCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                        labelText: '年利(%)', hintText: '無利息なら 0'),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  TextField(
                    controller: dayCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '返済日（毎月）'),
                  ),
                  const SizedBox(height: 8),
                  // 💡 奨学金のように「卒業後から返済」があるので開始年月を持つ
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('返済開始', style: TextStyle(fontSize: 14)),
                    subtitle: const Text('この月から予想残高に反映されます',
                        style: TextStyle(fontSize: 12, color: AppColors.subtle)),
                    trailing: Text('${start.year}年${start.month}月'),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: start,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2060),
                        helpText: '返済開始の月を選ぶ',
                      );
                      if (picked != null) {
                        setLocal(() => start = DateTime(picked.year, picked.month));
                      }
                    },
                  ),
                  const Text('引き落とし方法', style: TextStyle(fontSize: 12, color: AppColors.subtle)),
                  Wrap(
                    spacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('口座から', style: TextStyle(fontSize: 12)),
                        selected: method.isEmpty,
                        onSelected: (_) => setLocal(() => method = ''),
                      ),
                      ...cards.map((c) => ChoiceChip(
                            label: Text(c, style: const TextStyle(fontSize: 12)),
                            selected: method == c,
                            onSelected: (_) => setLocal(() => method = c),
                          )),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: firstCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '初回だけ違う金額（任意）',
                      hintText: '例: 第1回 9800円',
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  TextField(
                    controller: monthlyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: '2回目以降の返済額を指定（任意）',
                      hintText: '空欄なら残りを回数で割って計算',
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  const Divider(height: 24),
                  const Text('頭金（任意）',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  const Text('最初にまとめて払うぶん。借入額には含みません。',
                      style: TextStyle(fontSize: 12, color: AppColors.subtle)),
                  TextField(
                    controller: downCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '頭金(円)'),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('支払日', style: TextStyle(fontSize: 14)),
                    trailing: Text(downDate == null
                        ? '未設定'
                        : '${downDate!.year}/${downDate!.month}/${downDate!.day}'),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: downDate ?? appState.clockNow(),
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2060),
                        helpText: '頭金を払う日',
                      );
                      if (picked != null) setLocal(() => downDate = picked);
                    },
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('口座から', style: TextStyle(fontSize: 12)),
                        selected: downMethod.isEmpty,
                        onSelected: (_) => setLocal(() => downMethod = ''),
                      ),
                      ...cards.map((c) => ChoiceChip(
                            label: Text(c, style: const TextStyle(fontSize: 12)),
                            selected: downMethod == c,
                            onSelected: (_) => setLocal(() => downMethod = c),
                          )),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (first > 0)
                    Text('初回 ¥${yenNum(first)} ＋ 2回目以降 ¥${yenNum(monthly)} × ${count - 1}回',
                        style: const TextStyle(fontWeight: FontWeight.bold))
                  else
                    Text('毎月 ¥${yenNum(monthly)} × $count回',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                  if (count > 0)
                    Text(
                      '支払総額 ¥${yenNum(preview.totalRepayment)}',
                      style: const TextStyle(fontSize: 12, color: AppColors.subtle),
                    ),
                  if ((int.tryParse(downCtrl.text) ?? 0) > 0)
                    Text(
                      '総額 ¥${yenNum(preview.totalPrice)}'
                      '（頭金 ¥${yenNum(preview.downPayment)} ＋ 借入 ¥${yenNum(principal)}）',
                      style: const TextStyle(fontSize: 12, color: AppColors.subtle),
                    ),
                  if (count > 0)
                    Text(
                      '完済予定 '
                      '${DateTime(start.year, start.month + count - 1).year}年'
                      '${DateTime(start.year, start.month + count - 1).month}月',
                      style: const TextStyle(fontSize: 12, color: AppColors.subtle),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('キャンセル')),
              ElevatedButton(
                onPressed: !valid
                    ? null
                    : () {
                        if (edit == null) {
                          // 💡 頭金も同じ取引で入れる（以前は足したあとに書き換えて 2 回保存していた）
                          final down = int.tryParse(downCtrl.text) ?? 0;
                          final hasDown = down > 0 && downDate != null;
                          appState.addLoan(
                            name: nameCtrl.text,
                            principal: principal,
                            totalCount: count,
                            startMonth: start,
                            interestRate: rate,
                            payDay: int.tryParse(dayCtrl.text) ?? 27,
                            method: method,
                            monthlyOverride: override,
                            firstPaymentAmount: first,
                            downPayment: hasDown ? down : 0,
                            downPaymentDate: hasDown ? downDate : null,
                            downPaymentMethod: hasDown ? downMethod : '',
                          );
                        } else {
                          // 💡 書き換えは取引の中で当てる（画面はローンを直接書き換えない。取り込み中なら当てずに断る）
                          appState.updateLoan(
                              edit.id,
                              (l) => l
                                ..name = nameCtrl.text.trim()
                                ..principal = principal
                                ..totalCount = count
                                ..startMonth = start
                                ..interestRate = rate
                                ..payDay = (int.tryParse(dayCtrl.text) ?? 27).clamp(1, 31)
                                ..method = method
                                ..monthlyOverride = override
                                ..firstPaymentAmount = first
                                ..downPayment = int.tryParse(downCtrl.text) ?? 0
                                ..downPaymentDate = downDate
                                ..downPaymentMethod = downMethod);
                        }
                        Navigator.pop(context);
                      },
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _empty(String text) => Center(child: Text(text, style: const TextStyle(color: AppColors.subtle)));

  bool _sameMonth(DateTime d) => d.year == _filterMonth.year && d.month == _filterMonth.month;

  // ───────────────────── カード請求 ─────────────────────
  Widget _cardList(AppState appState) {
    // 月で絞り込み（表示している日付＝利用日/支払日 の月で振り分け）
    var list = appState.payments.where((p) => _sameMonth(p.paymentDate)).toList();
    // 銀行確定(過去データ)は既定で非表示
    if (!_showBank) list = list.where((p) => p.source != PaymentSource.bank).toList();
    // この月に存在するカード一覧
    final cards = list.map((p) => p.cardName).toSet().toList()..sort();
    if (_filterCard != null && !cards.contains(_filterCard)) _filterCard = null;
    if (_filterCard != null) list = list.where((p) => p.cardName == _filterCard).toList();
    // 文字・金額で検索
    list = list.where(_matchesSearch).toList();
    // 並び替え（日付／金額 × 昇順／降順）
    switch (_sortMode) {
      case _SortMode.dateAsc:
        list.sort((a, b) => a.paymentDate.compareTo(b.paymentDate));
        break;
      case _SortMode.dateDesc:
        list.sort((a, b) => b.paymentDate.compareTo(a.paymentDate));
        break;
      case _SortMode.amountAsc:
        list.sort((a, b) => a.amount.compareTo(b.amount));
        break;
      case _SortMode.amountDesc:
        list.sort((a, b) => b.amount.compareTo(a.amount));
        break;
    }
    // 💡 合計と「分割を足すか」の判定は AppState（画面では計算しない）
    final totals = appState.paymentListTotals(
      month: _filterMonth,
      shown: list,
      card: _filterCard,
      searching: _search.trim().isNotEmpty,
    );
    final searchTotal = totals.shownTotal;
    final installmentPart = totals.installmentPart;

    return Column(
      children: [
        // 月の切り替え。何の日付で振り分けているかを添える（一律に「請求」と呼ばない）
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Row(
            children: [
              IconButton(
                tooltip: '前の月',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => setState(() =>
                    _filterMonth = DateTime(_filterMonth.year, _filterMonth.month - 1)),
              ),
              Expanded(
                child: Column(
                  children: [
                    Text('${_filterMonth.year}年${_filterMonth.month}月',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text('利用日・支払日が${_filterMonth.month}月の明細',
                        style: const TextStyle(fontSize: 12, color: Colors.black54)),
                  ],
                ),
              ),
              IconButton(
                tooltip: '次の月',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => setState(() =>
                    _filterMonth = DateTime(_filterMonth.year, _filterMonth.month + 1)),
              ),
            ],
          ),
        ),
        // 🔍 検索（利用先・カード・金額）
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: '利用先・カード・金額',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _search.isEmpty
                  ? null
                  : IconButton(
                      tooltip: '検索をやめる',
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () => setState(() {
                        _search = '';
                        _searchCtrl.clear();
                      }),
                    ),
              isDense: true,
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.7),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
        ),
        // 💡 絞り込み・並び・表示対象を、選んでいる状態が文字で読めるボタンにする
        //   （以前は横スクロールのチップで長いカード名が切れ、並びと銀行確定はアイコンだけだった）
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              ActionChip(
                avatar: _filterCard == null
                    ? const Icon(Icons.credit_card, size: 16)
                    : CardIcon(_filterCard!, size: 18),
                label: Text(
                  'カード：${_filterCard ?? 'すべて'} ▾',
                  overflow: TextOverflow.ellipsis,
                ),
                onPressed: () => _pickCardFilter(cards),
              ),
              PopupMenuButton<_SortMode>(
                tooltip: '並べ替え',
                initialValue: _sortMode,
                onSelected: (v) => setState(() => _sortMode = v),
                itemBuilder: (_) => [
                  for (final m in _SortMode.values)
                    PopupMenuItem(value: m, child: Text(_sortLabel(m))),
                ],
                child: Chip(
                  avatar: const Icon(Icons.swap_vert, size: 16),
                  label: Text('並び：${_sortLabel(_sortMode)} ▾'),
                ),
              ),
              FilterChip(
                label: const Text('引落確定も表示'),
                selected: _showBank,
                onSelected: (v) => setState(() => _showBank = v),
              ),
            ],
          ),
        ),
        // 💡 合計・件数・分割の内数を別々の行にする（長いカード名と合計を同じ行に詰めない）
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('合計 ${formatYen(searchTotal + installmentPart)}',
                      style: TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold, color: Colors.red[700])),
                  const Spacer(),
                  Text('${list.length}件',
                      style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ],
              ),
              // 💡 分割払いは各カードの請求に含めて落ちる。上の合計に入っている「内数」。
              //   警告色にはしない（不足や失敗ではないので）。説明はⓘから。
              if (installmentPart > 0)
                Row(
                  children: [
                    Text('うち分割 ${formatYen(installmentPart)}（合計に含む）',
                        style: const TextStyle(fontSize: 12, color: Colors.black87)),
                    IconButton(
                      tooltip: '分割の内訳について',
                      visualDensity: VisualDensity.compact,
                      iconSize: 16,
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('うち分割'),
                          content: const Text(
                              '分割払いは、組んだカードの毎月の請求に含まれて口座から引かれます。'
                              'そのため上の合計に入っています。別に足すと二重に数えることになります。'),
                          actions: [
                            TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('閉じる')),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? _empty('この月の請求はありません')
              : ListView(
                  children: list.asMap().entries.map((entry) {
                    final i = entry.key;
                    final p = entry.value;
                    final actions = _actionsFor(appState, p);
                    return SwipeToDelete(
                      // 重複IDが残っていても衝突しないよう index を併用
                      itemKey: ValueKey('pay_${i}_${p.id}'),
                      onDelete: () => appState.removePayment(p.id),
                      // 💡 本文と金額・操作を分けた行（狭い幅では金額を下段へ）
                      child: PaymentRow(
                        payment: p,
                        actions: actions,
                        onTap: () => _showPaymentDetail(appState, p, actions),
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }

  String _sortLabel(_SortMode m) => switch (m) {
        _SortMode.dateAsc => '日付が古い順',
        _SortMode.dateDesc => '日付が新しい順',
        _SortMode.amountAsc => '金額が安い順',
        _SortMode.amountDesc => '金額が高い順',
      };

  // 💡 支払いの種類。似た名前のカード（三井OLIVE と 三井OLIVE（デビット））を見分けるため
  static String cardKindLabel(String card) {
    if (card.contains('デビット')) return 'デビット（使った時点で口座から引かれる）';
    if (card.contains('ポイントペイ')) return 'プリペイド（チャージ済みの残高から払う）';
    return 'クレジット（あとで請求・引き落とし）';
  }

  // 💡 カードの絞り込み。横スクロールのチップでは長い名前が切れていたので、
  //   全名称と支払いの種類が読める一覧から選ぶ。
  Future<void> _pickCardFilter(List<String> cards) async {
    const all = '\u0000all'; // 「すべて」を表す値（カード名と被らない）
    final picked = await showAppSheet<String>(context, (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('カードで絞り込む',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                    IconButton(
                      tooltip: '閉じる',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.all_inclusive),
                title: const Text('すべてのカード'),
                trailing: _filterCard == null ? const Icon(Icons.check, color: Colors.pink) : null,
                onTap: () => Navigator.pop(ctx, all),
              ),
              for (final c in cards)
                ListTile(
                  leading: CardIcon(c, size: 28),
                  title: Text(c), // 全名称（切らない）
                  subtitle: Text(cardKindLabel(c), style: const TextStyle(fontSize: 12)),
                  trailing: _filterCard == c ? const Icon(Icons.check, color: Colors.pink) : null,
                  onTap: () => Navigator.pop(ctx, c),
                ),
              if (cards.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('この月の明細はまだありません',
                      style: TextStyle(color: Colors.black54)),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ));
    if (picked == null || !mounted) return;
    setState(() => _filterCard = picked == all ? null : picked);
  }

  // 明細ごとにできる操作。対象外のもの（Amazon以外のカード付け替え、分割できない金額）は出さない。
  PaymentActions _actionsFor(AppState appState, Payment p) => PaymentActions(
        onEditNote: () => _editNote(appState, p),
        onTogglePaid: () => appState.togglePaid(p.id),
        onDelete: () => _confirmDelete(appState, p),
        onMoveCard: appState.isAmazonPayment(p) ? () => _moveAmazon(appState, p) : null,
        onInstallment: canInstallment(p.cardName, p.amount)
            ? () => _convertToInstallment(appState, p)
            : null,
      );

  Future<void> _confirmDelete(AppState appState, Payment p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('この明細を削除'),
        content: Text('${p.cardName}  ${formatYen(p.amount)}\n'
            'ゴミ箱に移します（右上のゴミ箱から戻せます）。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('キャンセル')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('削除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok == true) appState.removePayment(p.id);
  }

  // 💡 行をタップしたときの詳細。省略された名前・利用先の全文と、状態の意味、操作を出す。
  //   （以前は行タップ＝利用先の編集だった。編集は詳細の中のボタンから）
  void _showPaymentDetail(AppState appState, Payment p, PaymentActions actions) {
    final status = paymentStatusLabel(p);
    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 72,
                child: Text(label, style: const TextStyle(fontSize: 13, color: Colors.black54)),
              ),
              Expanded(child: Text(value, style: const TextStyle(fontSize: 14))),
            ],
          ),
        );
    void run(VoidCallback f) {
      Navigator.pop(context);
      f();
    }

    showAppSheet(context, (_) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text('明細の詳細',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                  ),
                  IconButton(
                    tooltip: '閉じる',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              row('カード', p.cardName),
              row('金額', formatYen(p.amount)),
              row('種別', paymentSourceLabel(p.source)),
              row(p.source == PaymentSource.usage ? '利用日' : '支払日',
                  DateFormat('yyyy/M/d HH:mm').format(p.paymentDate)),
              row('利用先', p.note.isEmpty ? '未入力' : p.note),
              // 💡 どの引き落としに数えているか（手入力の日付がずれていないか確かめられる）
              if (p.source != PaymentSource.bank && !p.infoOnly)
                row('引落予定', () {
                  final d = appState.drawDateForUsage(p.cardName, p.paymentDate);
                  return d == null
                      ? '締め日・引落日が未登録のカード'
                      : '${d.month}月${d.day}日（${appState.closingLabelOf(p.cardName)}）';
                }()),
              if (status != null) row('状態', status),
              if (p.infoOnly)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('他のカードで計上済みのため、合計にも予想残高にも入れていません。',
                      style: TextStyle(fontSize: 12, color: Colors.black54)),
                ),
              if (p.paid && !p.infoOnly)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('支払済みの目印です。「カード請求（未払い）」の集計から外れます。'
                      '予想残高の計算は変わりません。',
                      style: TextStyle(fontSize: 12, color: Colors.black54)),
                ),
              const Divider(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton(
                      onPressed: () => run(actions.onEditNote), child: const Text('利用先を編集')),
                  if (actions.onMoveCard != null)
                    OutlinedButton(
                        onPressed: () => run(actions.onMoveCard!),
                        child: const Text('支払いカードを変更')),
                  if (actions.onInstallment != null)
                    OutlinedButton(
                        onPressed: () => run(actions.onInstallment!),
                        child: const Text('分割払いへ変更')),
                  OutlinedButton(
                      onPressed: () => run(actions.onTogglePaid),
                      child: Text(p.paid ? '未払いに戻す' : '支払済みにする')),
                  TextButton(
                      onPressed: () => run(actions.onDelete),
                      child: const Text('削除', style: TextStyle(color: Colors.red))),
                ],
              ),
            ],
          ),
        ));
  }

  // 💡 Amazonの明細を、実際に使ったカードへ付け替える。
  //   既にカード会社の通知で同じ日・同じ金額が入っていれば二重になるので付け替えない。
  Future<void> _moveAmazon(AppState appState, Payment p) async {
    final cards = appState.cardChoices
        .where((c) => c != AppState.kOtherCard)
        .toList();
    final picked = await showAppSheet<String>(context, (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('どのカードで払いましたか？',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text('${DateFormat('M/d').format(p.paymentDate)}・¥${yenNum(p.amount)}',
                      style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
                  const SizedBox(height: 4),
                  const Text(
                    'Amazonのメールには支払いカードが載らないため、既定は Amazonマスター として'
                    '計上しています。別のカードで払ったなら選び直してください。',
                    style: TextStyle(fontSize: 12, color: AppColors.subtle),
                  ),
                ],
              ),
            ),
            const Divider(),
            ...cards.map((c) {
              return ListTile(
                leading: CardIcon(c, size: 28),
                title: Text(c),
                onTap: () => Navigator.pop(context, c),
              );
            }),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final ok = appState.moveAmazonPaymentTo(p.id, picked);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? '$picked の支出に計上しました'
          : '$picked に同じ日・同じ金額の明細があるため、記録のみに戻しました'),
    ));
  }

  // 💡 「これ何の支払いだっけ」を後から書けるように。
  //   メール由来の明細に書いたメモも、次の取り込みで消えないようにしてある。
  void _editNote(AppState appState, Payment p) {
    final ctrl = TextEditingController(text: p.note);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${p.cardName} ¥${yenNum(p.amount)}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: '利用先',
            hintText: '例: Amazonで購入',
          ),
          onSubmitted: (_) {
            appState.setPaymentNote(p.id, ctrl.text);
            Navigator.pop(context);
          },
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
          ElevatedButton(
            onPressed: () {
              appState.setPaymentNote(p.id, ctrl.text);
              Navigator.pop(context);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  void _addCard(AppState appState) {
    // 💡 設定で追加したカードも選べるように、一覧は AppState から取る
    final cards = appState.cardChoices;
    String card = cards.first;
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController(); // 何に使ったか（例: Amazonで購入）
    DateTime date = appState.clockNow();
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        // ⚠️ 以前は「カード請求を追加／請求額／支払日」で、引き落とし日を入れる画面に見えた。
        //   ところが計算はこの日付を「利用日」として扱う（締め日で、どの月の引き落としに
        //   入るかを決める）。引き落とし日（例: 11/10）を入れると翌月（12月）にずれていた。
        //   利用日を入れてもらい、どの引き落としに入るかをその場で見せる。
        builder: (context, setLocal) {
          final drawDate = appState.drawDateForUsage(card, date);
          return AlertDialog(
          title: const Text('カードの利用を追加'),
          content: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButton<String>(
                value: card,
                isExpanded: true,
                items: cards.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                onChanged: (v) => setLocal(() => card = v!),
              ),
              TextField(controller: amountCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '利用額(円)')),
              TextField(
                controller: noteCtrl,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: '利用先（任意）',
                  hintText: '例: Amazonで購入',
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('利用日（カードを使った日）'),
                trailing: Text(DateFormat('M/d').format(date)),
                onTap: () async {
                  final d = await showDatePicker(context: context, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2030));
                  if (d != null) setLocal(() => date = d);
                },
              ),
              Text(
                drawDate == null
                    ? 'このカードは締め日・引き落とし日が未登録です。設定の「カードの締め日・引き落とし日」で登録すると、正しい月の引き落としに入ります。'
                    : '→ ${drawDate.month}月${drawDate.day}日の引き落としに入ります'
                        '（${appState.closingLabelOf(card)}）',
                style: TextStyle(
                    fontSize: 12,
                    color: drawDate == null ? Colors.orange[900] : Colors.black87),
              ),
            ],
          ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
            ElevatedButton(
              onPressed: () {
                appState.addPayment(
                  cardName: card,
                  amount: int.tryParse(amountCtrl.text) ?? 0,
                  date: date,
                  note: noteCtrl.text,
                );
                Navigator.pop(context);
              },
              child: const Text('保存'),
            ),
          ],
        );
        },
      ),
    );
  }

  // 💡 カード請求を分割払いへ変換（回数を入力、金利はカード規則で自動判定）
  void _convertToInstallment(AppState appState, Payment p) {
    final countCtrl = TextEditingController(text: '3');
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          final count = int.tryParse(countCtrl.text) ?? 0;
          final valid = count >= 2;
          return AlertDialog(
            title: const Text('分割に変換'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${p.cardName}  ¥${yenNum(p.amount)}'),
                Text('分割可能: ¥${yenNum(minInstallmentAmount(p.cardName))}以上',
                    style: const TextStyle(fontSize: 12, color: AppColors.subtle)),
                const SizedBox(height: 8),
                TextField(
                  controller: countCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '分割回数（2回以上）'),
                  onChanged: (_) => setLocal(() {}),
                ),
                const SizedBox(height: 8),
                if (!valid)
                  const Text('2回以上を入力してください', style: TextStyle(color: Colors.red, fontSize: 12))
                else
                  _InstallmentPlanPreview(
                      plan: appState.installmentPlanOf(p.cardName, p.amount, count),
                      cardName: p.cardName,
                      count: count),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
              ElevatedButton(
                onPressed: valid
                    ? () {
                        appState.convertPaymentToInstallment(p.id, count);
                        Navigator.pop(context);
                      }
                    : null,
                child: const Text('分割にする'),
              ),
            ],
          );
        },
      ),
    );
  }

  // ───────────────────── 分割払い ─────────────────────
  Widget _installmentList(AppState appState) {
    if (appState.installments.isEmpty) return _empty('分割払いはありません');
    return ListView(
      children: appState.installments.asMap().entries.map((entry) {
        final i = entry.value;
        final style = i.cardName.isNotEmpty ? cardStyleOf(i.cardName) : null;
        final fee = i.totalWithInterest - i.totalAmount;
        final remaining = appState.remainingMonthsOf(i); // 経過に応じた残回数
        final done = remaining <= 0;
        return SwipeToDelete(
          itemKey: ValueKey('inst_${entry.key}_${i.id}'),
          onDelete: () => appState.removeInstallment(i.id),
          child: Card(
            child: ListTile(
              leading: Icon(done ? Icons.check_circle : Icons.calendar_view_month,
                  color: done ? Colors.green : (style?.color ?? Colors.deepOrange)),
              title: Text(i.name),
              subtitle: Text(
                  '総額¥${yenNum(i.totalAmount)} / ${i.installmentCount}回 / ${done ? '完済' : '残$remaining回'}'
                  '${i.interestRate > 0 ? '\n金利${i.interestRate.toStringAsFixed(1)}% (手数料¥${yenNum(fee)})' : ''}'),
              isThreeLine: i.interestRate > 0,
              trailing: Text(done ? '完済' : '月¥${yenNum(i.monthlyAmount)}',
                  style: TextStyle(
                      fontWeight: FontWeight.bold, color: done ? Colors.green : null)),
              onTap: () => _editInstallment(appState, i),
            ),
          ),
        );
      }).toList(),
    );
  }

  // 分割回数を編集（金利込みで月額再計算）
  void _editInstallment(AppState appState, Installment inst) {
    final countCtrl = TextEditingController(text: inst.installmentCount.toString());
    final cards = appState.cardChoices
        .where((c) => c != AppState.kOtherCard)
        .toList();
    String? card = inst.cardName.trim().isEmpty ? null : inst.cardName;
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          final count = int.tryParse(countCtrl.text) ?? 0;
          final valid = count >= 2 && card != null;
          return AlertDialog(
            title: const Text('分割払いを編集'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${inst.name}  元金¥${yenNum(inst.totalAmount)}'),
                const SizedBox(height: 8),
                // 💡 分割はカードの請求に含めて落ちるので、カードが決まっていないと
                //   引き落とし日も金額も割り当てられない。
                const Text('どのカードで組んだか（必須）',
                    style: TextStyle(fontSize: 12, color: AppColors.subtle)),
                DropdownButton<String>(
                  value: card,
                  isExpanded: true,
                  hint: const Text('カードを選ぶ'),
                  items: cards
                      .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                      .toList(),
                  onChanged: (v) => setLocal(() => card = v),
                ),
                if (card == null)
                  const Text('カードを選ぶまで保存できません',
                      style: TextStyle(color: Colors.red, fontSize: 12)),
                const SizedBox(height: 8),
                TextField(
                  controller: countCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '分割回数（2回以上）'),
                  onChanged: (_) => setLocal(() {}),
                ),
                const SizedBox(height: 8),
                if (!valid)
                  const Text('2回以上を入力してください', style: TextStyle(color: Colors.red, fontSize: 12))
                else
                  // 💡 選び直したカード（card）で見込みを出す。保存も同じカードで計算する
                  _InstallmentPlanPreview(
                      plan: appState.installmentPlanOf(card!, inst.totalAmount, count),
                      cardName: card!,
                      count: count),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
              ElevatedButton(
                onPressed: valid
                    ? () {
                        appState.editInstallment(inst.id,
                            count: count, cardName: card);
                        Navigator.pop(context);
                      }
                    : null,
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _addInstallment(AppState appState) {
    final nameCtrl = TextEditingController();
    final totalCtrl = TextEditingController();
    final countCtrl = TextEditingController(text: '12');
    // 💡 分割はカードの請求に含まれて落ちるので、どのカードかが分からないと
    //   引き落とし日も金額も決まらない。カードは必須にする。
    final cards = appState.cardChoices
        .where((c) => c != AppState.kOtherCard)
        .toList();
    String? card = cards.isNotEmpty ? cards.first : null;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('分割払いを追加'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '品名')),
              TextField(controller: totalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '総額(円)')),
              TextField(controller: countCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '回数')),
              const SizedBox(height: 12),
              const Text('どのカードで組んだか（必須）',
                  style: TextStyle(fontSize: 12, color: AppColors.subtle)),
              DropdownButton<String>(
                value: card,
                isExpanded: true,
                hint: const Text('カードを選ぶ'),
                items: cards
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setLocal(() => card = v),
              ),
              const Text('選んだカードの引き落とし日に、この月額が含まれて落ちます。',
                  style: TextStyle(fontSize: 12, color: AppColors.subtle)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
            ElevatedButton(
              onPressed: card == null
                  ? null
                  : () {
                      appState.addInstallment(
                        name: nameCtrl.text,
                        totalAmount: int.tryParse(totalCtrl.text) ?? 0,
                        count: int.tryParse(countCtrl.text) ?? 1,
                        cardName: card!,
                      );
                      Navigator.pop(context);
                    },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  // ───────────────────── 定期支払い ─────────────────────
  Widget _subscriptionList(AppState appState) {
    if (appState.subscriptions.isEmpty) return _empty('定期支払いはありません');
    return ListView(
      children: appState.subscriptions
          .map((s) => SwipeToDelete(
                itemKey: Key(s.id),
                onDelete: () => appState.removeSubscription(s.id),
                child: Card(
                  child: ListTile(
                    leading: const Icon(Icons.subscriptions, color: Colors.purple),
                    title: Text(s.title),
                    subtitle: Text('毎月${s.payDay}日 ・ ${s.methodLabel}'
                        '${s.startMonth != null ? ' ・ ${yearMonthLabel(s.startMonth)}から' : ''}'),
                    trailing: Text(yen(s.amount), style: const TextStyle(fontWeight: FontWeight.bold)),
                    onTap: () => _editSubscriptionMethod(appState, s),
                  ),
                ),
              ))
          .toList(),
    );
  }

  void _addSubscription(AppState appState) {
    final titleCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final dayCtrl = TextEditingController(text: '1');
    String method = ''; // '' = 口座振替
    final now = appState.clockNow();
    DateTime? startMonth = DateTime(now.year, now.month); // 💡 新規は今月を初期値にする
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('定期支払いを追加'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'サービス名')),
                TextField(controller: amountCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '金額(円)')),
                TextField(controller: dayCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '支払日(日)')),
                const SizedBox(height: 12),
                const Text('支払い方法', style: TextStyle(fontSize: 12, color: AppColors.subtle)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      label: const Text('口座振替', style: TextStyle(fontSize: 12)),
                      selected: method.isEmpty,
                      onSelected: (_) => setLocal(() => method = ''),
                    ),
                    ChoiceChip(
                      label: const Text('手動で払う', style: TextStyle(fontSize: 12)),
                      selected: method == kManualPayMethod,
                      onSelected: (_) => setLocal(() => method = kManualPayMethod),
                    ),
                    ...appState.cardChoices.map((c) => ChoiceChip(
                          label: Text(c, style: const TextStyle(fontSize: 12)),
                          selected: method == c,
                          onSelected: (_) => setLocal(() => method = c),
                        )),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _methodHint(method),
                  style: const TextStyle(fontSize: 12, color: AppColors.subtle),
                ),
                const SizedBox(height: 12),
                MonthPickerField(
                  label: '開始月（最初に使う月）',
                  value: startMonth,
                  fallback: DateTime(now.year, now.month),
                  onChanged: (m) => setLocal(() => startMonth = m),
                ),
                _firstDrawHint(appState, method, startMonth),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
            ElevatedButton(
              onPressed: () {
                appState.addSubscription(
                  title: titleCtrl.text,
                  amount: int.tryParse(amountCtrl.text) ?? 0,
                  payDay: int.tryParse(dayCtrl.text) ?? 1,
                  method: method,
                  startMonth: startMonth,
                );
                Navigator.pop(context);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  // 支払い方法の説明文
  String _methodHint(String method) {
    if (method.isEmpty) return '口座から自動で引かれます（引き落とし一覧に出ます）';
    if (method == kManualPayMethod) {
      return '自分で払います。払った月に一覧から記録すると残高に反映され、その月はもう聞かれません';
    }
    return 'カードの請求に含まれます（口座からは別途引きません）';
  }

  // 最初に口座から落ちる月の説明（開始月と支払い方法から。計算は AppState）
  Widget _firstDrawHint(AppState appState, String method, DateTime? startMonth) {
    final first = appState.subscriptionFirstDrawMonth(method, startMonth);
    if (first == null) return const SizedBox.shrink();
    final isCard = method.isNotEmpty && method != kManualPayMethod;
    return Text(
      '${yearMonthLabel(startMonth)}の利用から支出に載せます。'
      '口座から最初に落ちるのは${yearMonthLabel(first)}${isCard ? '（カードの引き落とし日）' : ''}です',
      style: const TextStyle(fontSize: 12, color: AppColors.subtle),
    );
  }

  // 既存の定期支払いの支払い方法・開始月を変更
  void _editSubscriptionMethod(AppState appState, Subscription sub) {
    String method = sub.method;
    DateTime? startMonth = sub.startMonth;
    final now = appState.clockNow();
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('${sub.title} の設定'),
          content: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('支払い方法', style: TextStyle(fontSize: 12, color: AppColors.subtle)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    label: const Text('口座振替', style: TextStyle(fontSize: 12)),
                    selected: method.isEmpty,
                    onSelected: (_) => setLocal(() => method = ''),
                  ),
                  ChoiceChip(
                    label: const Text('手動で払う', style: TextStyle(fontSize: 12)),
                    selected: method == kManualPayMethod,
                    onSelected: (_) => setLocal(() => method = kManualPayMethod),
                  ),
                  ...appState.cardChoices.map((c) => ChoiceChip(
                        label: Text(c, style: const TextStyle(fontSize: 12)),
                        selected: method == c,
                        onSelected: (_) => setLocal(() => method = c),
                      )),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _methodHint(method),
                style: const TextStyle(fontSize: 12, color: AppColors.subtle),
              ),
              const SizedBox(height: 12),
              MonthPickerField(
                label: '開始月（最初に使う月）',
                value: startMonth,
                fallback: DateTime(now.year, now.month),
                allowUnset: true,
                unsetHint: '未設定です。これまでどおり、どの月の支出にも載せます',
                onChanged: (m) => setLocal(() => startMonth = m),
              ),
              _firstDrawHint(appState, method, startMonth),
            ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
            ElevatedButton(
              onPressed: () {
                appState.editSubscription(sub.id, method: method, startMonth: startMonth);
                Navigator.pop(context);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  // ───────────────────── ATM引き出し ─────────────────────
  Widget _withdrawalList(AppState appState) {
    final list = [...appState.withdrawals]..sort((a, b) => b.date.compareTo(a.date));
    if (list.isEmpty) return _empty('引き出し履歴はありません');
    return ListView(
      children: list
          .map((w) => SwipeToDelete(
                itemKey: Key(w.id),
                onDelete: () => appState.removeWithdrawal(w.id),
                child: Card(
                  child: ListTile(
                    leading: const Icon(Icons.atm, color: Colors.brown),
                    title: Text(yen(w.amount)),
                    subtitle: Text('${DateFormat('M/d').format(w.date)}${w.memo.isNotEmpty ? ' / ${w.memo}' : ''}'),
                  ),
                ),
              ))
          .toList(),
    );
  }

  void _addWithdrawal(AppState appState) {
    final amountCtrl = TextEditingController();
    final memoCtrl = TextEditingController();
    DateTime date = appState.clockNow();
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('ATM引き出しを追加'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: amountCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '金額(円)')),
              TextField(controller: memoCtrl, decoration: const InputDecoration(labelText: 'メモ')),
              // 💡 引き出し＝口座のお金が財布へ移る（AppState.addWithdrawal）
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('保存すると、口座の残高から引いて財布の現金に足します（消すと元に戻ります）',
                    style: TextStyle(fontSize: 12, color: AppColors.subtle)),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('日付'),
                trailing: Text(DateFormat('M/d').format(date)),
                onTap: () async {
                  final d = await showDatePicker(context: context, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime(2030));
                  if (d != null) setLocal(() => date = d);
                },
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('キャンセル')),
            ElevatedButton(
              onPressed: () {
                appState.addWithdrawal(date: date, amount: int.tryParse(amountCtrl.text) ?? 0, memo: memoCtrl.text);
                Navigator.pop(context);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }
}

// 支払いの出所バッジ（銀行確定/請求予定/利用/手動）

// 💡 分割の見込み（金利と月額）。「分割に変換」と「分割払いを編集」で共通。
class _InstallmentPlanPreview extends StatelessWidget {
  const _InstallmentPlanPreview({required this.plan, required this.cardName, required this.count});
  final ({double rate, bool free, int monthly}) plan;
  final String cardName;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(plan.free ? '金利: 無料（$cardNameの2・3回）' : '金利(年率): ${plan.rate.toStringAsFixed(1)}%',
            style: TextStyle(fontSize: 12, color: plan.free ? Colors.green : Colors.grey)),
        const SizedBox(height: 4),
        Text('月額 ¥${yenNum(plan.monthly)} × $count回',
            style: const TextStyle(fontWeight: FontWeight.bold)),
      ],
    );
  }
}
