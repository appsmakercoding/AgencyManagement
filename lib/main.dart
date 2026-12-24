// APPVER 6
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:file_selector/file_selector.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:excel/excel.dart' as xl;
import 'package:shared_preferences/shared_preferences.dart';

const blue = Color(0xFF0B2A5B), gold = Color(0xFFD9A62E);
late SharedPreferences sp;
Map db = {'agencies': []};
Future<void> save() => sp.setString('db', jsonEncode(db));
String uid() => DateTime.now().microsecondsSinceEpoch.toString();
double num_(dynamic v) {
  var s = '${v ?? ''}'.replaceAll(',', '').trim();
  for (var i = 0; i < 10; i++) { s = s.replaceAll('০১২৩৪৫৬৭৮৯'[i], '$i'); }
  return double.tryParse(s) ?? 0;
}
String tk(double v) => '৳${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 2)}';
double work(Map w) => w['p'] == true ? num_(w['r']) * num_(w['q']) / 100 : num_(w['r']) * num_(w['q']);
double base(Map e) => e['manual'] == true ? num_(e['total'])
    : (e['works'] as List).fold(0.0, (s, w) => s + work(w)) + num_(e['fixed']) + num_(e['bonus']) - num_(e['cut']);
double total(Map e) {
  final adv = e['manual'] == true && e['v'] != 2 ? 0.0 : num_(e['adv']);
  final n = base(e) - adv;
  return ((n + n * num_(e['fee']) / 1000) * 100).round() / 100;
}
List pays(Map e) => e['pays'] ?? (e['paid'] == true ? [{'amt': total(e), 'trx': e['trx'], 'date': e['date']}] : []);
double paidAmt(Map e) => pays(e).fold(0.0, (s, p) => s + num_(p['amt']));
bool locked(Map e) => e['approved'] == true || e['paid'] == true || pays(e).isNotEmpty;

double advGiven(Map a, String id, [String upto = '9999-99']) => ((a['advances'] ?? []) as List)
    .where((x) => x['id'] == id && '${x['date']}'.padRight(7).substring(0, 7).compareTo(upto) <= 0)
    .fold(0.0, (s, x) => s + num_(x['amt']));
double advUsed(Map a, String id, [String? skip]) => (a['months'] as Map).entries
    .where((m) => m.key != skip && m.value[id] != null)
    .fold(0.0, (s, m) => s + num_(m.value[id]['adv']));
void applyAdv(Map a, String id, String month, Map e) {
  if (locked(e)) return;
  e['v'] = 2;
  if (e['adv'] is String && e['adv'] != '') return;
  final left = advGiven(a, id, month) - advUsed(a, id, month);
  final most = left < base(e) ? left : base(e);
  e['adv'] = most > 0 ? most : 0.0;
}

Map<String, Map> rows(Map a, String month) {
  final saved = (a['months'][month] ?? {}) as Map;
  final out = <String, Map>{};
  for (final m in a['members']) {
    final old = saved[m['id']];
    if (old != null && !locked(old)) { for (final k in ['name', 'phone', 'method', 'code']) { old[k] = m[k]; } }
    final Map e = old ?? {'name': m['name'], 'code': m['code'], 'phone': m['phone'], 'method': m['method'], 'manual': false, 'works': [], 'fixed': m['fixed'], 'paid': false};
    applyAdv(a, m['id'], month, e);
    out[m['id']] = e;
  }
  saved.forEach((k, v) => out.putIfAbsent(k, () => v));
  return out;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  sp = await SharedPreferences.getInstance();
  final s = sp.getString('db');
  if (s != null) db = jsonDecode(s);
  runApp(MaterialApp(
    title: 'Agency Management', debugShowCheckedModeBanner: false,
    theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: blue), appBarTheme: const AppBarTheme(backgroundColor: blue, foregroundColor: Colors.white)),
    builder: (c, child) => Column(children: [
      Expanded(child: child!),
      const Material(color: blue, child: SafeArea(top: false, child: SizedBox(width: double.infinity, child: Padding(padding: EdgeInsets.all(6), child: Text('Powered by Hasan', textAlign: TextAlign.center, style: TextStyle(color: gold)))))),
    ]),
    home: const Home()));
}

void toast(BuildContext c, String m) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));
Future<void> copy(BuildContext c, String v) async { await Clipboard.setData(ClipboardData(text: v)); if (c.mounted) toast(c, 'কপি হয়েছে: $v'); }
String label(Map e) => '${e['code'] ?? ''}'.isEmpty ? '${e['name']}' : '${e['name']} (${e['code']})';
bool usedTrx(String t) => (db['agencies'] as List).any((a) => (a['months'] as Map).values.any((m) => (m as Map).values.any((e) => pays(e).any((p) => '${p['trx']}'.toLowerCase() == t.toLowerCase()))));

Future<List<String>?> form(BuildContext c, String title, List<String> labels, [List? init]) {
  final t = List.generate(labels.length, (i) => TextEditingController(text: '${init?[i] ?? ''}'));
  return showDialog<List<String>>(context: c, builder: (c) => AlertDialog(
    title: Text(title),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < labels.length; i++) TextField(controller: t[i], decoration: InputDecoration(labelText: labels[i]))])),
    actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('বাতিল')),
      FilledButton(onPressed: () => Navigator.pop(c, t.map((x) => x.text.trim()).toList()), child: const Text('ঠিক আছে'))]));
}
Future<bool> sure(BuildContext c, String q) async => await showDialog<bool>(context: c, builder: (c) => AlertDialog(content: Text(q), actions: [
  TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('না')),
  TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('হ্যাঁ'))])) ?? false;

class Home extends StatefulWidget { const Home({super.key}); @override State<Home> createState() => _Home(); }
class _Home extends State<Home> {
  Future<void> done() async { await save(); setState(() {}); }
  Future<void> agency([Map? a]) async {
    final r = await form(context, 'এজেন্সি', ['এজেন্সির নাম', 'এজেন্সি কোড'], a == null ? null : [a['name'], a['code']]);
    if (r == null || !mounted) return;
    final list = db['agencies'] as List;
    if (r[0].isEmpty || r[1].isEmpty) return toast(context, 'নাম ও কোড দুটোই দিন');
    if (list.any((x) => x != a && x['code'] == r[1])) return toast(context, 'এই কোড আগে ব্যবহার হয়েছে');
    if (a == null) { list.add({'id': uid(), 'name': r[0], 'code': r[1], 'members': [], 'rates': [], 'months': {}}); }
    else { a['name'] = r[0]; a['code'] = r[1]; }
    await done();
  }

  @override
  Widget build(BuildContext context) {
    final list = db['agencies'] as List;
    return Scaffold(
      appBar: AppBar(title: const Text('Agency Management'), actions: [PopupMenuButton<int>(
        onSelected: (v) async {
          if (v == 0) {
            final name = 'agency_backup_${DateTime.now().toString().substring(0, 10)}.json';
            await SharePlus.instance.share(ShareParams(files: [XFile.fromData(utf8.encode(jsonEncode(db)), mimeType: 'application/json')], fileNameOverrides: [name]));
          } else if (v == 1) {
            final f = await openFile();
            if (f == null || !context.mounted || !await sure(context, 'বর্তমান ডেটা মুছে ব্যাকআপ ফিরিয়ে আনবেন?')) return;
            try { final d = jsonDecode(await f.readAsString()); if (d['agencies'] is! List) throw 'x'; db = d; await done(); }
            catch (_) { if (context.mounted) toast(context, 'ব্যাকআপ ফাইল সঠিক নয়'); }
          } else {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const Summary()));
          }
        },
        itemBuilder: (_) => const [PopupMenuItem(value: 2, child: Text('মাসিক সারাংশ')), PopupMenuItem(value: 0, child: Text('ব্যাকআপ ফাইল পাঠান')), PopupMenuItem(value: 1, child: Text('ফাইল থেকে রিস্টোর'))])]),
      floatingActionButton: FloatingActionButton.extended(icon: const Icon(Icons.add_business), label: const Text('এজেন্সি'), onPressed: agency),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        ...dashboard(context, list),
      ]));
  }

  List<Widget> dashboard(BuildContext context, List list) {
    final now = DateTime.now();
    final month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    double sum = 0, paid = 0;
    var members = 0;
    final cards = <Widget>[];
    for (final a in list) {
      double t = 0, p = 0;
      for (final e in rows(a, month).values) { t += total(e); p += paidAmt(e); }
      sum += t; paid += p; members += (a['members'] as List).length;
      cards.add(Card(child: InkWell(
        onTap: () async { await Navigator.push(context, MaterialPageRoute(builder: (_) => Agency(a))); setState(() {}); },
        onLongPress: () async { if (await sure(context, '${a['name']} ও তার সব হিসাব মুছবেন?')) { list.remove(a); await done(); } },
        child: Column(children: [
          ListTile(leading: const CircleAvatar(backgroundColor: blue, child: Icon(Icons.business, color: gold)),
            title: Text(a['name']), subtitle: Text('কোড: ${a['code'] ?? '-'}  •  ${a['members'].length} জন\nপরিশোধিত ${tk(p)}  •  বাকি ${tk(t - p)}'),
            trailing: IconButton(icon: const Icon(Icons.edit), onPressed: () => agency(a))),
          LinearProgressIndicator(value: t > 0 ? (p / t).clamp(0.0, 1.0) : 0, color: gold, minHeight: 6),
        ]))));
    }
    Widget stat(String title, String value, Color c) => Expanded(child: Card(color: c, child: Padding(padding: const EdgeInsets.all(14), child: Column(children: [
      Text(title, style: const TextStyle(color: Colors.white70)),
      FittedBox(child: Text(value, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold))),
    ]))));
    return [
      Card(color: blue, child: ListTile(leading: Image.asset('assets/icon.png', width: 52),
        title: Text('মাস: $month', style: const TextStyle(color: Colors.white70)),
        subtitle: Text('মোট প্রাপ্য ${tk(sum)}', style: const TextStyle(color: gold, fontSize: 24, fontWeight: FontWeight.bold)))),
      Row(children: [stat('পরিশোধিত', tk(paid), Colors.green.shade700), stat('বাকি', tk(sum - paid), Colors.red.shade700)]),
      Row(children: [stat('এজেন্সি', '${list.length}', Colors.indigo), stat('সদস্য', '$members', Colors.teal)]),
      const SizedBox(height: 8),
      FilledButton.tonalIcon(icon: const Icon(Icons.bar_chart), label: const Text('মাসিক সারাংশ'),
        onPressed: () async { await Navigator.push(context, MaterialPageRoute(builder: (_) => const Summary())); setState(() {}); }),
      const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: Text('আমার এজেন্সি', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
      if (list.isEmpty) const Center(child: Text('নিচের বাটন চেপে প্রথম এজেন্সি যোগ করুন')),
      ...cards,
      const SizedBox(height: 80),
    ];
  }
}

class Agency extends StatefulWidget { final Map a; const Agency(this.a, {super.key}); @override State<Agency> createState() => _Agency(); }
class _Agency extends State<Agency> {
  DateTime d = DateTime.now();
  String q = '';
  bool onlyDue = false;
  String get month => '${d.year}-${d.month.toString().padLeft(2, '0')}';
  Future<void> done() async { await save(); setState(() {}); }

  Future<void> member([Map? m]) async {
    final r = await form(context, 'সদস্য', ['নাম', 'সদস্য কোড', 'মোবাইল নম্বর', 'মাধ্যম (বিকাশ/নগদ)', 'নির্দিষ্ট বেতন (না থাকলে ০)'],
        m == null ? ['', '', '', 'বিকাশ', '0'] : [m['name'], m['code'], m['phone'], m['method'], m['fixed']]);
    if (r == null || r[0].isEmpty) return;
    final data = {'name': r[0], 'code': r[1], 'phone': r[2], 'method': r[3], 'fixed': r[4]};
    if (m == null) { widget.a['members'].add({'id': uid(), ...data}); } else { m.addAll(data); }
    await done();
  }

  Future<void> open(String id) async {
    String? next = id;
    while (next != null && mounted) {
      final current = next;
      final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => Entry(widget.a, month, current, jsonDecode(jsonEncode(rows(widget.a, month)[current])))));
      if (!mounted) return;
      setState(() {});
      next = null;
      if (ok == true) {
        final all = rows(widget.a, month);
        final keys = all.keys.toList();
        final i = keys.indexOf(current);
        for (final k in [...keys.skip(i + 1), ...keys.take(i)]) { if (all[k]!['paid'] != true) { next = k; break; } }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.a, all = rows(a, month);
    double sum = 0, paid = 0;
    for (final e in all.values) { sum += total(e); paid += paidAmt(e); }
    return Scaffold(
      appBar: AppBar(title: Text(a['name']), actions: [
        IconButton(icon: const Icon(Icons.table_view), tooltip: 'Excel রিপোর্ট', onPressed: () => exportCsv(a, month)),
        IconButton(icon: const Icon(Icons.upload_file), tooltip: 'সদস্য আমদানি', onPressed: () async { await importCsv(context, a, month); if (mounted) setState(() {}); }),IconButton(icon: const Icon(Icons.price_change), tooltip: 'কাজ ও রেট',
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Rates(a))))]),
      floatingActionButton: FloatingActionButton(onPressed: member, child: const Icon(Icons.person_add)),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 90), children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => d = DateTime(d.year, d.month - 1))),
          Text('মাস: $month', style: const TextStyle(fontSize: 18)),
          IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => d = DateTime(d.year, d.month + 1)))]),
        Card(child: ListTile(title: Text('মোট: ${tk(sum)}'), subtitle: Text('পরিশোধিত: ${tk(paid)}   বাকি: ${tk(sum - paid)}'))),
        Wrap(spacing: 8, children: [
          FilledButton(onPressed: () => makePdf(a['name'], '${a['code'] ?? '-'}', month, all.values.toList(), false), child: const Text('প্রাথমিক PDF')),
          FilledButton(onPressed: () => makePdf(a['name'], '${a['code'] ?? '-'}', month, all.values.toList(), true), child: const Text('পেইড PDF'))]),
        OutlinedButton.icon(icon: const Icon(Icons.verified), label: const Text('এই মাসের হিসাব অনুমোদন'), onPressed: () async {
          if (!await sure(context, 'টাকা থাকা সব হিসাব অনুমোদন করে লক করবেন?')) return;
          final m = (a['months'] as Map).putIfAbsent(month, () => <String, dynamic>{});
          for (final x in all.entries) { if (total(x.value) > 0) { x.value['approved'] = true; m[x.key] = x.value; } }
          await done();
        }),
        TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'নাম, কোড বা নম্বর'), onChanged: (v) => setState(() => q = v.toLowerCase())),
        FilterChip(label: const Text('শুধু বাকি'), selected: onlyDue, onSelected: (v) => setState(() => onlyDue = v)),
        for (final id in all.keys.where((k) => '${label(all[k]!)} ${all[k]!['phone']}'.toLowerCase().contains(q) && (!onlyDue || total(all[k]!) - paidAmt(all[k]!) > 0))) Card(child: ListTile(
          title: Text(label(all[id]!)),
          subtitle: Text('${all[id]!['method']}: ${all[id]!['phone']}\n${all[id]!['paid'] == true ? '✅ পেইড' : paidAmt(all[id]!) > 0 ? '◐ আংশিক, বাকি ${tk(total(all[id]!) - paidAmt(all[id]!))}' : all[id]!['approved'] == true ? '☑ অনুমোদিত' : '⏳ বাকি'}'),
          trailing: Text(tk(total(all[id]!)), style: const TextStyle(fontSize: 16)),
          onTap: () => open(id),
          onLongPress: () async {
            final found = (a['members'] as List).where((m) => m['id'] == id);
            if (found.isEmpty) return;
            final m = found.first;
            final v = await showDialog<int>(context: context, builder: (c) => SimpleDialog(children: [
              SimpleDialogOption(onPressed: () => Navigator.pop(c, 1), child: const Text('সদস্যের তথ্য বদলান')),
              SimpleDialogOption(onPressed: () => Navigator.pop(c, 2), child: const Text('সদস্য বাদ দিন'))]));
            if (v == 1) await member(m);
            if (v == 2 && context.mounted && await sure(context, 'বাদ দেবেন?')) { a['members'].remove(m); await done(); }
          })),
      ]));
  }
}

class Entry extends StatefulWidget {
  final Map a, e; final String month, id;
  const Entry(this.a, this.month, this.id, this.e, {super.key});
  @override State<Entry> createState() => _Entry();
}
class _Entry extends State<Entry> {
  Map get e => widget.e;
  Future<void> store() async {
    (widget.a['months'] as Map).putIfAbsent(widget.month, () => <String, dynamic>{})[widget.id] = e;
    await save();
  }
  Widget field(String key, String title) => TextFormField(key: ValueKey(key), initialValue: '${e[key] ?? ''}',
      decoration: InputDecoration(labelText: title), onChanged: (v) => setState(() => e[key] = v));

  Future<void> addWork(bool pct, [Map? old]) async {
    final r = await form(context, pct ? 'শতকরা কমিশন' : 'প্রতি কাজে কমিশন',
        ['কাজের নাম', pct ? 'শতাংশ (%)' : 'প্রতি কাজের রেট', pct ? 'কাজের মোট টাকা' : 'কাজের সংখ্যা'],
        old == null ? null : [old['n'], old['r'], '']);
    if (r == null || r[0].isEmpty) return;
    setState(() => e['works'].add({'n': r[0], 'r': r[1], 'q': r[2], 'p': pct}));
    final rates = widget.a['rates'] as List;
    if (!rates.any((x) => x['n'] == r[0])) rates.add({'n': r[0], 'r': r[1], 'p': pct});
  }

  Future<void> pay() async {
    if (total(e) <= 0) return toast(context, 'আগে টাকার পরিমাণ দিন');
    final due = total(e) - paidAmt(e);
    final r = await form(context, '${e['phone']} নম্বরে টাকা', ['টাকার পরিমাণ', 'Transaction ID', 'তারিখ'],
        [tk(due).substring(1), '', DateTime.now().toString().substring(0, 10)]);
    if (r == null || !mounted) return;
    final amt = num_(r[0]);
    if (amt <= 0 || amt > due + 0.005) return toast(context, 'টাকার পরিমাণ সঠিক নয়');
    if (r[1].isEmpty) return toast(context, 'Transaction ID দিন');
    if (usedTrx(r[1])) return toast(context, 'এই Transaction ID আগে ব্যবহার হয়েছে');
    e['pays'] = [...pays(e), {'amt': amt, 'trx': r[1], 'date': r[2]}];
    e['paid'] = total(e) - paidAmt(e) < 0.005;
    await store();
    if (!mounted) return;
    setState(() {});
    final send = await showDialog<int>(context: context, builder: (c) => SimpleDialog(title: const Text('সদস্যকে মেসেজ পাঠাবেন?'), children: [
      SimpleDialogOption(onPressed: () => Navigator.pop(c, 1), child: const Text('WhatsApp')),
      SimpleDialogOption(onPressed: () => Navigator.pop(c, 2), child: const Text('SMS')),
      SimpleDialogOption(onPressed: () => Navigator.pop(c, 0), child: const Text('এখন না'))]));
    if (!mounted) return;
    if (send == 1 || send == 2) await sendMessage(context, widget.month, e, send == 1);
    if (mounted && e['paid'] == true) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    applyAdv(widget.a, widget.id, widget.month, e);
    final lock = locked(e), manual = e['manual'] == true, due = total(e) - paidAmt(e);
    return Scaffold(
      appBar: AppBar(title: Text('${label(e)} • ${widget.month}'), actions: [IconButton(icon: const Icon(Icons.history),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => History(widget.a, widget.id, label(e)))))]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: Column(children: [
          ListTile(title: Text(label(e)), subtitle: Text('${e['method']}: ${e['phone']}'),
            trailing: IconButton(icon: const Icon(Icons.copy), onPressed: () => copy(context, '${e['phone']}'))),
          TextButton.icon(icon: const Icon(Icons.copy), label: Text('বাকি টাকা কপি: ${tk(due)}'), onPressed: () => copy(context, tk(due).substring(1))),
        ])),
        if (!lock) ...[
          SwitchListTile(title: Text(manual ? 'ম্যানুয়াল' : 'অটোমেটিক'), value: manual, onChanged: (v) => setState(() => e['manual'] = v)),
          if (manual) field('total', 'মোট বেতন')
          else ...[
            for (final w in e['works']) ListTile(title: Text(w['n']), subtitle: Text('${w['r']}${w['p'] == true ? '%' : ' ৳'} × ${w['q']} = ${tk(work(w))}'),
              trailing: IconButton(icon: const Icon(Icons.delete), onPressed: () => setState(() => e['works'].remove(w)))),
            Wrap(spacing: 6, children: [
              for (final x in widget.a['rates']) ActionChip(label: Text(x['n']), onPressed: () => addWork(x['p'] == true, x)),
              OutlinedButton(onPressed: () => addWork(false), child: const Text('+ প্রতি কাজ')),
              OutlinedButton(onPressed: () => addWork(true), child: const Text('+ শতকরা'))]),
            field('fixed', 'নির্দিষ্ট বেতন'), field('bonus', 'বোনাস'), field('cut', 'কর্তন'),
          ],
          ListTile(title: Text('অগ্রিম কর্তন: ${tk(num_(e['adv']))}'), trailing: const Icon(Icons.edit), onTap: () async {
            final r = await form(context, 'অগ্রিম কর্তন (খালি রাখলে নিজে হিসাব হবে)', ['টাকা']);
            if (r != null) setState(() => e['adv'] = r[0]);
          }),
          field('fee', 'ক্যাশ আউট চার্জ, প্রতি হাজারে (না দিলে ০)'), field('note', 'নোট'),
        ],
        const SizedBox(height: 12),
        Text('মোট প্রাপ্য: ${tk(total(e))}\nপরিশোধিত: ${tk(paidAmt(e))}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        for (final p in pays(e)) Text('✅ ${tk(num_(p['amt']))} • ${p['trx']} • ${p['date']}'),
        if (!lock) FilledButton(onPressed: () async { await store(); if (context.mounted) Navigator.pop(context); }, child: const Text('সেভ করুন')),
        if (due > 0.005) OutlinedButton(onPressed: pay, child: const Text('টাকা পরিশোধ (পুরো বা আংশিক)')),
        TextButton.icon(icon: const Icon(Icons.receipt_long), label: const Text('বেতন স্লিপ PDF'), onPressed: () => payslip(widget.a, widget.month, e)),
        if (pays(e).isNotEmpty) Wrap(spacing: 8, children: [
          OutlinedButton(onPressed: () => sendMessage(context, widget.month, e, true), child: const Text('WhatsApp মেসেজ')),
          OutlinedButton(onPressed: () => sendMessage(context, widget.month, e, false), child: const Text('SMS'))]),
        if (lock) TextButton(child: Text(pays(e).isEmpty ? 'অনুমোদন বাতিল' : 'সব পেমেন্ট বাতিল'), onPressed: () async {
          if (!await sure(context, 'লক খুলবেন?')) return;
          if (pays(e).isEmpty) { e['approved'] = false; } else { e['pays'] = []; e['paid'] = false; }
          await store();
          setState(() {});
        }),
      ]));
  }
}

class History extends StatefulWidget {
  final Map a; final String id, name;
  const History(this.a, this.id, this.name, {super.key});
  @override State<History> createState() => _History();
}
class _History extends State<History> {
  @override
  Widget build(BuildContext context) {
    final a = widget.a, id = widget.id;
    final months = (a['months'] as Map).keys.where((k) => a['months'][k][id] != null).map((k) => '$k').toList()..sort();
    return Scaffold(
      appBar: AppBar(title: Text(widget.name)),
      floatingActionButton: FloatingActionButton.extended(label: const Text('অগ্রিম দিন'), onPressed: () async {
        final r = await form(context, 'অগ্রিম', ['টাকা', 'তারিখ (YYYY-MM-DD)'], ['', DateTime.now().toString().substring(0, 10)]);
        if (r == null || num_(r[0]) <= 0 || DateTime.tryParse(r[1]) == null) return;
        a['advances'] = [...?a['advances'], {'id': id, 'amt': r[0], 'date': r[1]}];
        await save();
        setState(() {});
      }),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Card(child: ListTile(title: Text('অগ্রিম বাকি: ${tk(advGiven(a, id) - advUsed(a, id))}'), subtitle: Text('মোট দেওয়া: ${tk(advGiven(a, id))}'))),
        for (final x in ((a['advances'] ?? []) as List).where((x) => x['id'] == id)) ListTile(title: Text('অগ্রিম ${tk(num_(x['amt']))}'), subtitle: Text('${x['date']}'),
          trailing: IconButton(icon: const Icon(Icons.delete), onPressed: () async {
            if (!await sure(context, 'এই অগ্রিম মুছবেন?')) return;
            a['advances'] = (a['advances'] as List).where((y) => y != x).toList();
            await save();
            setState(() {});
          })),
        const Divider(),
        for (final m in months.reversed) ListTile(title: Text(m), subtitle: Text('পরিশোধিত ${tk(paidAmt(a['months'][m][id]))}'), trailing: Text(tk(total(a['months'][m][id])))),
      ]));
  }
}

class Rates extends StatefulWidget { final Map a; const Rates(this.a, {super.key}); @override State<Rates> createState() => _Rates(); }
class _Rates extends State<Rates> {
  Future<void> edit(bool pct, [int? i]) async {
    final list = widget.a['rates'] as List;
    final r = await form(context, pct ? 'শতকরা রেট' : 'প্রতি কাজের রেট', ['কাজের নাম', pct ? 'শতাংশ' : 'টাকা'], i == null ? null : [list[i]['n'], list[i]['r']]);
    if (r == null || r[0].isEmpty) return;
    final x = {'n': r[0], 'r': r[1], 'p': pct};
    if (i == null) { list.add(x); } else { list[i] = x; }
    await save();
    setState(() {});
  }
  @override
  Widget build(BuildContext context) {
    final list = widget.a['rates'] as List;
    return Scaffold(appBar: AppBar(title: const Text('কাজ ও রেট')), body: ListView(padding: const EdgeInsets.all(12), children: [
      Wrap(spacing: 8, children: [
        FilledButton(onPressed: () => edit(false), child: const Text('+ প্রতি কাজ')),
        FilledButton(onPressed: () => edit(true), child: const Text('+ শতকরা'))]),
      for (var i = 0; i < list.length; i++) ListTile(title: Text(list[i]['n']), subtitle: Text('${list[i]['r']}${list[i]['p'] == true ? '%' : ' ৳'}'),
        onTap: () => edit(list[i]['p'] == true, i),
        trailing: IconButton(icon: const Icon(Icons.delete), onPressed: () async { list.removeAt(i); await save(); setState(() {}); })),
    ]));
  }
}

// Drawn with Flutter's text engine so that Bangla renders correctly.
Future<void> makePdf(String agency, String code, String month, List<Map> list, bool paid) async {
  const w = 1240.0, h = 1754.0;
  final blocks = <(String, double, bool)>[];
  double sum = 0;
  var n = 0;
  for (final e in list.where((e) => total(e) > 0 && (!paid || paidAmt(e) > 0))) {
    final amt = paid ? paidAmt(e) : total(e);
    sum += amt;
    var s = '${++n}. ${label(e)} — ${tk(amt)}';
    if (paid) s += '\nTransaction ID: ${pays(e).map((p) => p['trx']).join(', ')}';
    blocks.add((s, 28, false));
  }
  blocks.add(('${paid ? 'সর্বমোট পরিশোধিত' : 'সর্বমোট প্রাপ্য'}: ${tk(sum)}', 34, true));
  await renderPdf('$agency\nএজেন্সি কোড: $code\nমাস: $month\n${paid ? 'চূড়ান্ত পরিশোধিত হিসাব' : 'প্রাথমিক হিসাব'}', blocks, '${agency}_${month}_${paid ? 'paid' : 'draft'}.pdf');
}

Future<void> renderPdf(String head, List<(String, double, bool)> blocks, String filename) async {
  const w = 1240.0, h = 1754.0;
  final doc = pw.Document();
  late ui.PictureRecorder rec;
  late Canvas cv;
  double y = 0;
  double text(String s, double size, bool bold, double top) {
    final t = TextPainter(text: TextSpan(text: s, style: TextStyle(color: Colors.black, fontSize: size, fontWeight: bold ? FontWeight.bold : FontWeight.normal)), textDirection: TextDirection.ltr)..layout(maxWidth: w - 140);
    t.paint(cv, Offset(70, top));
    return t.height;
  }
  void start() {
    rec = ui.PictureRecorder();
    cv = Canvas(rec)..drawColor(Colors.white, BlendMode.src);
    y = 60 + text(head, 36, true, 60) + 30;
  }
  Future<void> end() async {
    text('Powered by Hasan', 22, false, h - 60);
    final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
    final png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    doc.addPage(pw.Page(pageFormat: PdfPageFormat.a4, margin: pw.EdgeInsets.zero, build: (_) => pw.Image(pw.MemoryImage(png))));
  }
  start();
  for (final b in blocks) {
    // long blocks are split into chunks of lines so nothing is cut off
    final lines = b.$1.split('\n');
    for (var i = 0; i < lines.length; i += 10) {
      final part = lines.skip(i).take(10).join('\n');
      final t = TextPainter(text: TextSpan(text: part, style: TextStyle(fontSize: b.$2)), textDirection: TextDirection.ltr)..layout(maxWidth: w - 140);
      if (y + t.height > h - 100) { await end(); start(); }
      y += text(part, b.$2, b.$3, y);
    }
    y += 24;
  }
  await end();
  await Printing.sharePdf(bytes: await doc.save(), filename: filename);
}

class Summary extends StatefulWidget { const Summary({super.key}); @override State<Summary> createState() => _Summary(); }
class _Summary extends State<Summary> {
  DateTime d = DateTime.now();
  @override
  Widget build(BuildContext context) {
    final month = '${d.year}-${d.month.toString().padLeft(2, '0')}';
    double sum = 0, paid = 0;
    final cards = <Widget>[];
    for (final a in db['agencies']) {
      double t = 0, p = 0;
      for (final e in rows(a, month).values) { t += total(e); p += paidAmt(e); }
      sum += t; paid += p;
      cards.add(Card(child: ListTile(title: Text('${a['name']} (${a['code'] ?? '-'})'), subtitle: Text('মোট ${tk(t)}\nপরিশোধিত ${tk(p)}   বাকি ${tk(t - p)}'))));
    }
    return Scaffold(appBar: AppBar(title: const Text('মাসিক সারাংশ')), body: ListView(padding: const EdgeInsets.all(12), children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => d = DateTime(d.year, d.month - 1))),
        Text('মাস: $month'),
        IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => d = DateTime(d.year, d.month + 1)))]),
      Text('সব এজেন্সি: ${tk(sum)}\nপরিশোধিত: ${tk(paid)}   বাকি: ${tk(sum - paid)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      FilledButton.icon(icon: const Icon(Icons.admin_panel_settings), label: const Text('অ্যাডমিন PDF'), onPressed: () => adminPdf(month)),
      ...cards,
    ]));
  }
}

Future<void> payslip(Map a, String month, Map e) {
  var d = 'সদস্য: ${label(e)}';
  if (e['manual'] == true) {
    d += '\nমোট বেতন: ${tk(num_(e['total']))}';
  } else {
    for (final x in e['works']) { d += '\n${x['n']}: ${x['r']}${x['p'] == true ? '%' : ''} × ${x['q']} = ${tk(work(x))}'; }
    d += '\nনির্দিষ্ট বেতন: ${tk(num_(e['fixed']))}\nবোনাস: ${tk(num_(e['bonus']))}\nকর্তন: ${tk(num_(e['cut']))}';
  }
  d += '\nঅগ্রিম কর্তন: ${tk(num_(e['adv']))}\nক্যাশ আউট চার্জ (হাজারে): ${tk(num_(e['fee']))}';
  var p = 'পরিশোধিত: ${tk(paidAmt(e))}\nবাকি: ${tk(total(e) - paidAmt(e))}';
  for (final x in pays(e)) { p += '\n${x['date']} • ${tk(num_(x['amt']))} • ${x['trx']}'; }
  return renderPdf('${a['name']}\nবেতন স্লিপ: $month', [(d, 28, false), ('মোট প্রাপ্য: ${tk(total(e))}', 34, true), (p, 28, false)], 'slip_${e['name']}_$month.pdf');
}

Future<void> sendMessage(BuildContext c, String month, Map e, bool whatsapp) async {
  final last = pays(e).last;
  final text = '${e['name']}, $month মাসের ${tk(num_(last['amt']))} আপনার ${e['method']} নম্বরে পাঠানো হয়েছে। Transaction ID: ${last['trx']}';
  var n = '${e['phone']}';
  for (var i = 0; i < 10; i++) { n = n.replaceAll('০১২৩৪৫৬৭৮৯'[i], '$i'); }
  n = n.replaceAll(RegExp(r'[^0-9]'), '');
  if (n.startsWith('88')) n = n.substring(2);
  final uri = Uri.parse(whatsapp ? 'https://wa.me/88$n?text=${Uri.encodeComponent(text)}' : 'sms:$n?body=${Uri.encodeComponent(text)}');
  var ok = false;
  try { ok = await launchUrl(uri, mode: LaunchMode.externalApplication); } catch (_) {}
  if (!ok && c.mounted) toast(c, 'মেসেজ অ্যাপ খোলা যায়নি');
}

Future<void> exportCsv(Map a, String month) async {
  String q(Object? v) => '"${'${v ?? ''}'.replaceAll('"', '""')}"';
  final out = [['কোড', 'নাম', 'মাধ্যম', 'নম্বর', 'মোট', 'পরিশোধিত', 'বাকি', 'Transaction ID'].map(q).join(',')];
  for (final e in rows(a, month).values) {
    out.add([q(e['code']), q(e['name']), q(e['method']), '="${'${e['phone']}'.replaceAll('"', '')}"', total(e), paidAmt(e), total(e) - paidAmt(e), q(pays(e).map((p) => p['trx']).join(' | '))].join(','));
  }
  await SharePlus.instance.share(ShareParams(files: [XFile.fromData(utf8.encode('\uFEFF${out.join('\r\n')}'), mimeType: 'text/csv')], fileNameOverrides: ['${a['name']}_$month.csv']));
}

List<List<String>> parseCsv(String s) {
  final out = <List<String>>[];
  var row = <String>[], cell = '', quoted = false;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (quoted) {
      if (c != '"') { cell += c; } else if (i + 1 < s.length && s[i + 1] == '"') { cell += '"'; i++; } else { quoted = false; }
    } else if (c == '"') { quoted = true; }
    else if (c == ',') { row.add(cell.trim()); cell = ''; }
    else if (c == '\n') { out.add(row..add(cell.trim())); row = []; cell = ''; }
    else if (c != '\r') { cell += c; }
  }
  if (cell.isNotEmpty || row.isNotEmpty) out.add(row..add(cell.trim()));
  return out;
}

// Salary upload for one agency and month. Columns: code, name, number, method, salary.
Future<void> importCsv(BuildContext c, Map a, String month) async {
  final choice = await showDialog<int>(context: c, builder: (c) => SimpleDialog(title: Text('বেতন আপলোড: $month'), children: [
    SimpleDialogOption(onPressed: () => Navigator.pop(c, 1), child: const Text('Excel/CSV ফাইল আপলোড')),
    SimpleDialogOption(onPressed: () => Navigator.pop(c, 2), child: const Text('নমুনা Excel ফাইল নিন'))]));
  if (choice == 2) {
    final book = xl.Excel.createExcel();
    final sheet = book['Sheet1'];
    sheet.appendRow(['সদস্য কোড', 'নাম', 'নম্বর', 'মাধ্যম', 'বেতন'].map((x) => xl.TextCellValue(x)).toList());
    for (final m in a['members']) {
      sheet.appendRow([m['code'], m['name'], m['phone'], m['method'], ''].map((x) => xl.TextCellValue('${x ?? ''}')).toList());
    }
    await SharePlus.instance.share(ShareParams(files: [XFile.fromData(Uint8List.fromList(book.encode()!), mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')], fileNameOverrides: ['salary_$month.xlsx']));
  }
  if (choice != 1) return;
  final f = await openFile();
  if (f == null || !c.mounted) return;
  try {
    final bytes = await f.readAsBytes();
    final List<List<String>> data = bytes.length > 1 && bytes[0] == 0x50 && bytes[1] == 0x4B
        ? xl.Excel.decodeBytes(bytes).tables.values.first.rows.map((r) => r.map((x) => '${x?.value ?? ''}'.trim()).toList()).toList()
        : parseCsv(utf8.decode(bytes).replaceFirst('\uFEFF', ''));
    final members = a['members'] as List;
    final current = rows(a, month);
    final found = <(Map, double)>[];
    final errors = <String>[];
    final seen = <String>{};
    var fresh = 0, mismatch = 0, skipped = 0;
    double sum = 0;
    for (var i = 1; i < data.length; i++) {
      final v = List.generate(5, (j) => j < data[i].length ? data[i][j] : '');
      if (v.every((x) => x.isEmpty)) continue;
      final code = v[0].replaceFirst(RegExp(r'\.0$'), '');
      var phone = v[2].replaceFirst(RegExp(r'\.0$'), '').replaceAll(RegExp(r'[="\s-]'), '');
      if (phone.length == 10 && phone.startsWith('1')) phone = '0$phone';
      final amount = num_(v[4]);
      if (code.isEmpty || !seen.add(code) || amount <= 0) { errors.add('সারি ${i + 1}: কোড বা বেতন ঠিক নেই'); continue; }
      final old = members.where((m) => m['code'] == code);
      Map m;
      if (old.isEmpty) {
        if (v[1].isEmpty || phone.isEmpty) { errors.add('সারি ${i + 1}: নতুন সদস্যের নাম ও নম্বর দিন'); continue; }
        m = <String, dynamic>{'id': '${uid()}_$i', 'code': code, 'name': v[1], 'phone': phone, 'method': v[3].isEmpty ? 'বিকাশ' : v[3], 'fixed': '0'};
        fresh++;
      } else {
        m = old.first;
        if (current[m['id']] != null && locked(current[m['id']]!)) { skipped++; continue; }
        if (phone.isNotEmpty && phone != '${m['phone']}') mismatch++;
      }
      found.add((m, amount));
      sum += amount;
    }
    if (!c.mounted) return;
    var msg = '$month মাস\n${found.length} জনের বেতন বসবে (নতুন $fresh)\nমোট ${tk(sum)}\nলক থাকায় বাদ: $skipped\nভুল সারি: ${errors.length}';
    if (errors.isNotEmpty) msg += '\n${errors.take(5).join('\n')}';
    if (mismatch > 0) msg += '\nসতর্কতা: $mismatch জনের নম্বর মেলেনি, অ্যাপের নম্বরই থাকবে';
    if (!await sure(c, '$msg\n\nসেভ করবেন?')) return;
    final saved = (a['months'] as Map).putIfAbsent(month, () => <String, dynamic>{});
    for (final x in found) {
      final m = x.$1;
      if (!members.contains(m)) members.add(m);
      final e = current[m['id']] ?? <String, dynamic>{'name': m['name'], 'code': m['code'], 'phone': m['phone'], 'method': m['method'], 'works': [], 'fixed': '0', 'paid': false};
      e['manual'] = true;
      e['total'] = '${x.$2}';
      applyAdv(a, m['id'], month, e);
      saved[m['id']] = e;
    }
    await save();
  } catch (_) {
    if (c.mounted) toast(c, 'ফাইল পড়া যায়নি। নমুনা ফাইলের মতো .xlsx বা CSV UTF-8 দিন');
  }
}

Future<void> adminPdf(String month) {
  final blocks = <(String, double, bool)>[];
  double sum = 0, paid = 0;
  for (final a in db['agencies']) {
    blocks.add(('এজেন্সি: ${a['name']}  |  কোড: ${a['code'] ?? '-'}', 32, true));
    double t = 0, p = 0;
    var n = 0;
    for (final e in rows(a, month).values) {
      final total_ = total(e), got = paidAmt(e);
      t += total_; p += got;
      final status = total_ <= 0 ? 'হিসাব নেই' : total_ - got < 0.005 ? 'পরিশোধ' : got > 0 ? 'আংশিক পরিশোধ' : 'বাকি';
      var s = '${++n}. ${e['name']}  |  সদস্য কোড: ${e['code'] ?? '-'}\n${e['method']}: ${e['phone']}\nবেতন ${tk(total_)}  |  পরিশোধিত ${tk(got)}  |  বাকি ${tk(total_ - got)}\nস্ট্যাটাস: $status';
      for (final x in pays(e)) { s += '\n${tk(num_(x['amt']))}  |  TrxID: ${x['trx']}  |  তারিখ: ${x['date']}'; }
      blocks.add((s, 25, false));
    }
    blocks.add(('এজেন্সি মোট ${tk(t)}  |  পরিশোধিত ${tk(p)}  |  বাকি ${tk(t - p)}', 27, true));
    sum += t; paid += p;
  }
  blocks.add(('সর্বমোট ${tk(sum)}\nপরিশোধিত ${tk(paid)}\nবাকি ${tk(sum - paid)}', 34, true));
  return renderPdf('অ্যাডমিন রিপোর্ট (গোপনীয়)\nমাস: $month', blocks, 'admin_$month.pdf');
}
