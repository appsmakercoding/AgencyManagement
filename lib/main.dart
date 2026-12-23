import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:file_selector/file_selector.dart';
import 'package:share_plus/share_plus.dart';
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
    final old = saved[m['id']];
    if (old != null && old['paid'] != true) { for (final k in ['name', 'phone', 'method', 'code']) { old[k] = m[k]; } }
    out[m['id']] = old ?? {'name': m['name'], 'code': m['code'], 'phone': m['phone'], 'method': m['method'], 'manual': false, 'works': [], 'fixed': m['fixed'], 'paid': false};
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
bool usedTrx(String t) => (db['agencies'] as List).any((a) => (a['months'] as Map).values.any((m) => (m as Map).values.any((e) => e['paid'] == true && '${e['trx']}'.toLowerCase() == t.toLowerCase())));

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
        Image.asset('assets/icon.png', height: 110),
        Center(child: Text('মোট এজেন্সি: ${list.length}  •  সদস্য: ${list.fold<int>(0, (s, a) => s + (a['members'] as List).length)}')),
        for (final a in list) Card(child: ListTile(
          leading: const Icon(Icons.business, color: gold), title: Text(a['name']), subtitle: Text('কোড: ${a['code'] ?? '-'}  •  ${a['members'].length} জন সদস্য'),
          trailing: IconButton(icon: const Icon(Icons.edit), onPressed: () => agency(a)),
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
          FilledButton(onPressed: () => makePdf(a['name'], '${a['code'] ?? '-'}', month, all.values.toList(), false), child: const Text('প্রাথমিক PDF')),
          FilledButton(onPressed: () => makePdf(a['name'], '${a['code'] ?? '-'}', month, all.values.toList(), true), child: const Text('পেইড PDF'))]),
        for (final id in all.keys) Card(child: ListTile(
          title: Text(label(all[id]!)),
          subtitle: Text('${all[id]!['method']}: ${all[id]!['phone']}\n${all[id]!['paid'] == true ? '✅ পেইড' : '⏳ বাকি'}'),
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
      appBar: AppBar(title: Text('${label(e)} • ${widget.month}')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: Column(children: [
          ListTile(title: Text(label(e)), subtitle: Text('${e['method']}: ${e['phone']}'),
            trailing: IconButton(icon: const Icon(Icons.copy), tooltip: 'নম্বর কপি', onPressed: () => copy(context, '${e['phone']}'))),
          TextButton.icon(icon: const Icon(Icons.copy), label: Text('টাকার পরিমাণ কপি: ${tk(total(e))}'), onPressed: () => copy(context, tk(total(e)).substring(1))),
        ])),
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
            if (total(e) <= 0) return toast(context, 'আগে টাকার পরিমাণ দিন');
            await store();
            if (!context.mounted) return;
            final r = await form(context, '${e['phone']} নম্বরে ${tk(total(e))}', ['Transaction ID', 'তারিখ'], ['', DateTime.now().toString().substring(0, 10)]);
            if (r == null || !context.mounted) return;
            if (r[0].isEmpty) return toast(context, 'Transaction ID দিন');
            if (usedTrx(r[0])) return toast(context, 'এই Transaction ID আগে ব্যবহার হয়েছে');
            // assign one by one: addAll with a mixed map throws a type error
            e['paid'] = true;
            e['trx'] = r[0];
            e['date'] = r[1];
            await store();
            if (context.mounted) Navigator.pop(context, true);
          }, child: const Text('পেইড হিসেবে চিহ্নিত করুন')),
        ],
      ]));
  }
}

// Drawn with Flutter's text engine so that Bangla renders correctly.
Future<void> makePdf(String agency, String code, String month, List<Map> list, bool paid) async {
  const w = 1240.0, h = 1754.0;
  final blocks = <(String, double, bool)>[];
  double sum = 0;
  var n = 0;
  for (final e in list.where((e) => total(e) > 0 && (!paid || e['paid'] == true))) {
    sum += total(e);
    var s = '${++n}. ${label(e)} — ${tk(total(e))}';
    if (paid) s += '\nTransaction ID: ${e['trx']}';
    blocks.add((s, 28, false));
  }
  blocks.add(('${paid ? 'সর্বমোট পরিশোধিত' : 'সর্বমোট প্রাপ্য'}: ${tk(sum)}', 34, true));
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
    y = 60 + text('$agency\nএজেন্সি কোড: $code\nমাস: $month\n${paid ? 'চূড়ান্ত পরিশোধিত হিসাব' : 'প্রাথমিক হিসাব'}', 36, true, 60) + 30;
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
      for (final e in rows(a, month).values) { t += total(e); if (e['paid'] == true) p += total(e); }
      sum += t; paid += p;
      cards.add(Card(child: ListTile(title: Text('${a['name']} (${a['code'] ?? '-'})'), subtitle: Text('মোট ${tk(t)}\nপরিশোধিত ${tk(p)}   বাকি ${tk(t - p)}'))));
    }
    return Scaffold(appBar: AppBar(title: const Text('মাসিক সারাংশ')), body: ListView(padding: const EdgeInsets.all(12), children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => d = DateTime(d.year, d.month - 1))),
        Text('মাস: $month'),
        IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => d = DateTime(d.year, d.month + 1)))]),
      Text('সব এজেন্সি: ${tk(sum)}\nপরিশোধিত: ${tk(paid)}   বাকি: ${tk(sum - paid)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ...cards,
    ]));
  }
}
