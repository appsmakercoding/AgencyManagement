import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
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
double total(Map e) => e['manual'] == true ? num_(e['total'])
    : (e['works'] as List).fold(0.0, (s, w) => s + work(w)) + num_(e['fixed']) + num_(e['bonus']) - num_(e['adv']) - num_(e['cut']);

Map<String, Map> rows(Map a, String month) {
  final saved = (a['months'][month] ?? {}) as Map;
  final out = <String, Map>{};
  for (final m in a['members']) {
    out[m['id']] = saved[m['id']] ?? {'name': m['name'], 'phone': m['phone'], 'method': m['method'], 'manual': false, 'works': [], 'fixed': m['fixed'], 'paid': false};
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
  @override
  Widget build(BuildContext context) {
    final list = db['agencies'] as List;
    return Scaffold(
      appBar: AppBar(title: const Text('Agency Management'), actions: [PopupMenuButton<int>(
        onSelected: (v) async {
          if (v == 0) {
            await Clipboard.setData(ClipboardData(text: jsonEncode(db)));
          } else {
            final r = await form(context, 'ব্যাকআপ পেস্ট করুন (বর্তমান ডেটা মুছে যাবে)', ['ব্যাকআপ লেখা']);
            if (r == null) return;
            try { final d = jsonDecode(r[0]); if (d['agencies'] is List) { db = d; await done(); } } catch (_) {
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ব্যাকআপ সঠিক নয়')));
            }
          }
        },
        itemBuilder: (_) => const [PopupMenuItem(value: 0, child: Text('ব্যাকআপ কপি')), PopupMenuItem(value: 1, child: Text('রিস্টোর'))])]),
      floatingActionButton: FloatingActionButton.extended(icon: const Icon(Icons.add_business), label: const Text('এজেন্সি'), onPressed: () async {
        final r = await form(context, 'নতুন এজেন্সি', ['নাম']);
        if (r != null && r[0].isNotEmpty) { list.add({'id': uid(), 'name': r[0], 'members': [], 'rates': [], 'months': {}}); await done(); }
      }),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Image.asset('assets/icon.png', height: 110),
        Center(child: Text('মোট এজেন্সি: ${list.length}  •  সদস্য: ${list.fold<int>(0, (s, a) => s + (a['members'] as List).length)}')),
        for (final a in list) Card(child: ListTile(
          leading: const Icon(Icons.business, color: gold), title: Text(a['name']), subtitle: Text('${a['members'].length} জন সদস্য'),
          onTap: () async { await Navigator.push(context, MaterialPageRoute(builder: (_) => Agency(a))); setState(() {}); },
          onLongPress: () async { if (await sure(context, '${a['name']} ও তার সব হিসাব মুছবেন?')) { list.remove(a); await done(); } })),
      ]));
  }
}

class Agency extends StatefulWidget { final Map a; const Agency(this.a, {super.key}); @override State<Agency> createState() => _Agency(); }
class _Agency extends State<Agency> {
  DateTime d = DateTime.now();
  String get month => '${d.year}-${d.month.toString().padLeft(2, '0')}';
  Future<void> done() async { await save(); setState(() {}); }

  Future<void> member([Map? m]) async {
    final r = await form(context, 'সদস্য', ['নাম', 'মোবাইল নম্বর', 'মাধ্যম (বিকাশ/নগদ)', 'নির্দিষ্ট বেতন (না থাকলে ০)'],
        m == null ? ['', '', 'বিকাশ', '0'] : [m['name'], m['phone'], m['method'], m['fixed']]);
    if (r == null || r[0].isEmpty) return;
    final data = {'name': r[0], 'phone': r[1], 'method': r[2], 'fixed': r[3]};
    if (m == null) { widget.a['members'].add({'id': uid(), ...data}); } else { m.addAll(data); }
    await done();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.a, all = rows(a, month);
    double sum = 0, paid = 0;
    for (final e in all.values) { sum += total(e); if (e['paid'] == true) paid += total(e); }
    return Scaffold(
      appBar: AppBar(title: Text(a['name'])),
      floatingActionButton: FloatingActionButton(onPressed: member, child: const Icon(Icons.person_add)),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 90), children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => d = DateTime(d.year, d.month - 1))),
          Text('মাস: $month', style: const TextStyle(fontSize: 18)),
          IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => d = DateTime(d.year, d.month + 1)))]),
        Card(child: ListTile(title: Text('মোট: ${tk(sum)}'), subtitle: Text('পরিশোধিত: ${tk(paid)}   বাকি: ${tk(sum - paid)}'))),
        Wrap(spacing: 8, children: [
          FilledButton(onPressed: () => makePdf(a['name'], month, all.values.toList(), false), child: const Text('প্রাথমিক PDF')),
          FilledButton(onPressed: () => makePdf(a['name'], month, all.values.toList(), true), child: const Text('পেইড PDF'))]),
        for (final id in all.keys) Card(child: ListTile(
          title: Text(all[id]!['name']),
          subtitle: Text('${all[id]!['method']}: ${all[id]!['phone']}\n${all[id]!['paid'] == true ? '✅ পেইড' : '⏳ বাকি'}'),
          trailing: Text(tk(total(all[id]!)), style: const TextStyle(fontSize: 16)),
          onTap: () async { await Navigator.push(context, MaterialPageRoute(builder: (_) => Entry(a, month, id, jsonDecode(jsonEncode(all[id]))))); setState(() {}); },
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
  Widget field(String key, String label) => TextFormField(initialValue: '${e[key] ?? ''}',
      decoration: InputDecoration(labelText: label), onChanged: (v) => setState(() => e[key] = v));

  Future<void> addWork(bool pct, [Map? old]) async {
    final r = await form(context, pct ? 'শতকরা কমিশন' : 'প্রতি কাজে কমিশন',
        ['কাজের নাম', pct ? 'শতাংশ (%)' : 'প্রতি কাজের রেট', pct ? 'কাজের মোট টাকা' : 'কাজের সংখ্যা'],
        old == null ? null : [old['n'], old['r'], '']);
    if (r == null || r[0].isEmpty) return;
    setState(() => e['works'].add({'n': r[0], 'r': r[1], 'q': r[2], 'p': pct}));
    final rates = widget.a['rates'] as List;
    rates.removeWhere((x) => x['n'] == r[0]);
    rates.add({'n': r[0], 'r': r[1], 'p': pct});
  }

  @override
  Widget build(BuildContext context) {
    final locked = e['paid'] == true, manual = e['manual'] == true;
    return Scaffold(
      appBar: AppBar(title: Text('${e['name']} • ${widget.month}')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (locked) ...[
          Text('✅ পেইড (লক করা)\nপরিমাণ: ${tk(total(e))}\nTrxID: ${e['trx']}\nতারিখ: ${e['date']}'),
          TextButton(onPressed: () async { if (await sure(context, 'পেইড বাতিল করবেন?')) { setState(() => e['paid'] = false); await store(); } }, child: const Text('পেইড বাতিল')),
        ] else ...[
          SwitchListTile(title: Text(manual ? 'ম্যানুয়াল' : 'অটোমেটিক'), value: manual, onChanged: (v) => setState(() => e['manual'] = v)),
          if (manual) ...[KeyedSubtree(key: const ValueKey('t'), child: field('total', 'মোট প্রাপ্য টাকা'))]
          else ...[
            for (final w in e['works']) ListTile(title: Text(w['n']), subtitle: Text('${w['r']}${w['p'] == true ? '%' : ' ৳'} × ${w['q']} = ${tk(work(w))}'),
              trailing: IconButton(icon: const Icon(Icons.delete), onPressed: () => setState(() => e['works'].remove(w)))),
            Wrap(spacing: 6, children: [
              for (final x in widget.a['rates']) ActionChip(label: Text(x['n']), onPressed: () => addWork(x['p'] == true, x)),
              OutlinedButton(onPressed: () => addWork(false), child: const Text('+ প্রতি কাজ')),
              OutlinedButton(onPressed: () => addWork(true), child: const Text('+ শতকরা'))]),
            field('fixed', 'নির্দিষ্ট বেতন'), field('bonus', 'বোনাস'), field('adv', 'অগ্রিম'), field('cut', 'কর্তন'),
          ],
          field('note', 'নোট'),
          const SizedBox(height: 12),
          Text('মোট প্রাপ্য: ${tk(total(e))}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
          FilledButton(onPressed: () async { await store(); if (context.mounted) Navigator.pop(context); }, child: const Text('সেভ করুন')),
          OutlinedButton(onPressed: () async {
            if (total(e) <= 0) return;
            final r = await form(context, '${tk(total(e))} পেইড করবেন?', ['TrxID', 'তারিখ'], ['', DateTime.now().toString().substring(0, 10)]);
            if (r == null) return;
            e.addAll({'paid': true, 'trx': r[0], 'date': r[1]});
            await store();
            setState(() {});
          }, child: const Text('পেইড হিসেবে চিহ্নিত করুন')),
        ],
      ]));
  }
}

// Drawn with Flutter's text engine so that Bangla renders correctly.
Future<void> makePdf(String agency, String month, List<Map> list, bool paid) async {
  const w = 1240.0, h = 1754.0;
  final blocks = <(String, double, bool)>[];
  double sum = 0, due = 0;
  var n = 0;
  for (final e in list.where((e) => total(e) > 0)) {
    final isPaid = e['paid'] == true;
    if (paid && !isPaid) { due += total(e); continue; }
    sum += total(e);
    var s = '${++n}. ${e['name']} — ${tk(total(e))}\n${e['method']}: ${e['phone']}';
    if (e['manual'] != true) {
      for (final x in e['works']) { s += '\n• ${x['n']}: ${x['r']}${x['p'] == true ? '%' : ''} × ${x['q']} = ${tk(work(x))}'; }
      s += '\nবেতন ${tk(num_(e['fixed']))} | বোনাস ${tk(num_(e['bonus']))} | অগ্রিম ${tk(num_(e['adv']))} | কর্তন ${tk(num_(e['cut']))}';
    }
    if ('${e['note'] ?? ''}'.isNotEmpty) s += '\nনোট: ${e['note']}';
    if (paid) s += '\nTrxID: ${e['trx']} | তারিখ: ${e['date']}';
    blocks.add((s, 26, false));
  }
  blocks.add(('${paid ? 'মোট পরিশোধিত' : 'সর্বমোট প্রাপ্য'}: ${tk(sum)}${paid ? '\nবাকি: ${tk(due)}' : ''}', 34, true));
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
    y = 60 + text('$agency\nমাস: $month\n${paid ? 'পরিশোধিত হিসাব' : 'প্রাথমিক হিসাব (পরিশোধিত নয়)'}', 36, true, 60) + 30;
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
  await Printing.sharePdf(bytes: await doc.save(), filename: '${agency}_${month}_${paid ? 'paid' : 'draft'}.pdf');
}
