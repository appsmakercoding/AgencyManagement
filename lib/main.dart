// APPVER 14
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:google_fonts/google_fonts.dart';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as fm;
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
const cloudUrl = 'https://agencymanagement-a4d0f-default-rtdb.firebaseio.com';
Timer? timer;
bool sending = false;
Future<void> save() async {
  final before = sp.getString('db');
  final changes = diff(before == null ? {'agencies': []} : jsonDecode(before), db);
  if (changes.isNotEmpty) {
    final t = DateTime.now().toString().substring(0, 16);
    db['log'] = <dynamic>[for (final c in changes) {'t': t, 'm': c}, ...(db['log'] ?? [])].take(500).toList();
  }
  await sp.setString('db', jsonEncode(db));
  await sp.setBool('pending', true);
  timer?.cancel();
  timer = Timer(const Duration(seconds: 5), autoBackup);
}

Future<Map> call(String method, String link, [Object? body]) async {
  final client = HttpClient();
  try {
    final q = await client.openUrl(method, Uri.parse(link));
    if (body != null) { q.headers.contentType = ContentType.json; q.add(utf8.encode(jsonEncode(body))); }
    final r = await q.close().timeout(const Duration(seconds: 30));
    final data = jsonDecode(await r.transform(utf8.decoder).join());
    if (r.statusCode != 200) throw '${data['error'] is Map ? data['error']['message'] : data['error']}';
    return data ?? {};
  } finally {
    client.close();
  }
}

// Runs after each change and at start-up. Empty data never replaces the cloud copy.
Future<void> autoBackup() async {
  final key = sp.getString('key'), refresh = sp.getString('refresh');
  if (sending || key == null || refresh == null || sp.getBool('pending') != true || (db['agencies'] as List).isEmpty) return;
  sending = true;
  try {
    final auth = await call('POST', 'https://securetoken.googleapis.com/v1/token?key=$key', {'grant_type': 'refresh_token', 'refresh_token': refresh});
    final sent = jsonEncode(db), time = DateTime.now().toString().substring(0, 16);
    await call('PUT', '$cloudUrl/backup.json?auth=${auth['id_token']}', {'data': sent, 'time': time});
    await sp.setString('last', time);
    if (sent == jsonEncode(db)) await sp.setBool('pending', false);
  } catch (_) {
    // stays pending and is retried after the next change or app start
  } finally {
    sending = false;
  }
}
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

const periods = {'week': '৭ দিন', 'half': '১৫ দিন', 'month': 'মাসিক', 'quarter': '৩ মাস', 'year': '১ বছর'};
String ymd(DateTime d) => d.toString().substring(0, 10);
String periodKey(DateTime d, String? p) {
  if (p == 'week') return ymd(DateTime(d.year, d.month, d.day - (d.weekday - DateTime.saturday) % 7));
  if (p == 'half') return '${ymd(d).substring(0, 7)}-H${d.day <= 15 ? 1 : 2}';
  if (p == 'quarter') return '${d.year}-Q${(d.month - 1) ~/ 3 + 1}';
  return p == 'year' ? '${d.year}' : ymd(d).substring(0, 7);
}
DateTime shift(DateTime d, String? p, int n) {
  if (p == 'week') return DateTime(d.year, d.month, d.day + 7 * n);
  if (p == 'half') {
    if (n > 0) return d.day <= 15 ? DateTime(d.year, d.month, 16) : DateTime(d.year, d.month + 1, 1);
    return d.day <= 15 ? DateTime(d.year, d.month - 1, 16) : DateTime(d.year, d.month, 1);
  }
  if (p == 'year') return DateTime(d.year + n);
  return DateTime(d.year, d.month + (p == 'quarter' ? 3 : 1) * n);
}
// Last day of a period, used to decide which advances had been given by then.
String periodEnd(String k) {
  if (k.length == 4) return '$k-12-31';
  if (k.contains('-Q')) return '${k.substring(0, 4)}-${(int.parse(k.substring(6)) * 3).toString().padLeft(2, '0')}-31';
  if (k.contains('-H')) return '${k.substring(0, 7)}-${k.endsWith('1') ? '15' : '31'}';
  if (k.length == 7) return '$k-31';
  final d = DateTime.parse(k);
  return ymd(DateTime(d.year, d.month, d.day + 6));
}
String periodName(String k) {
  if (k.contains('-Q')) return '${k.substring(0, 4)} (${const ['Jan–Mar', 'Apr–Jun', 'Jul–Sep', 'Oct–Dec'][int.parse(k.substring(6)) - 1]})';
  if (k.contains('-H')) return '${k.substring(0, 7)} (${k.endsWith('1') ? '1–15' : '16–31'})';
  if (k.length == 10) return '$k – ${periodEnd(k)}';
  return k;
}

double advGiven(Map a, String id, [String? upto]) => ((a['advances'] ?? []) as List)
    .where((x) => x['id'] == id && (upto == null || '${x['date']}'.compareTo(periodEnd(upto)) <= 0))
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

final dark = ValueNotifier(false);
ThemeData look(Brightness b) {
  final t = ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: blue, brightness: b), appBarTheme: const AppBarTheme(backgroundColor: blue, foregroundColor: Colors.white));
  return t.copyWith(textTheme: GoogleFonts.hindSiliguriTextTheme(t.textTheme));
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  sp = await SharedPreferences.getInstance();
  final s = sp.getString('db');
  if (s != null) db = jsonDecode(s);
  dark.value = sp.getBool('dark') ?? false;
  english.value = sp.getBool('en') ?? false;
  autoBackup();
  runApp(ValueListenableBuilder<bool>(valueListenable: dark, builder: (_, isDark, __) => MaterialApp(
    title: 'Agency Management', debugShowCheckedModeBanner: false,
    theme: look(Brightness.light), darkTheme: look(Brightness.dark), themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
    builder: (c, child) => Lock(Column(children: [
      Expanded(child: child!),
      const Material(color: blue, child: SafeArea(top: false, child: SizedBox(width: double.infinity, child: Padding(padding: EdgeInsets.all(6), child: Text('Powered by Hasan', textAlign: TextAlign.center, style: TextStyle(color: gold)))))),
    ])),
    home: const Home())));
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
      for (var i = 0; i < labels.length; i++) TextField(controller: t[i], decoration: InputDecoration(labelText: tr(labels[i])))])),
    actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('বাতিল')),
      FilledButton(onPressed: () => Navigator.pop(c, t.map((x) => x.text.trim()).toList()), child: const Text('ঠিক আছে'))]));
}
Future<bool> sure(BuildContext c, String q) async => await showDialog<bool>(context: c, builder: (c) => AlertDialog(content: Text(q), actions: [
  TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('না')),
  TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('হ্যাঁ'))])) ?? false;

class Home extends StatefulWidget { const Home({super.key}); @override State<Home> createState() => _Home(); }
class _Home extends State<Home> {
  void relabel() => setState(() {});
  @override
  void initState() { super.initState(); english.addListener(relabel); }
  int tab = 0;
  Widget nav() => NavigationBar(selectedIndex: tab, onDestinationSelected: (v) => setState(() => tab = v), destinations: [
    NavigationDestination(icon: Icon(Icons.home), label: tr('হোম')), NavigationDestination(icon: Icon(Icons.business), label: tr('এজেন্সি')),
    NavigationDestination(icon: Icon(Icons.bar_chart), label: tr('রিপোর্ট')), NavigationDestination(icon: Icon(Icons.settings), label: tr('সেটিংস'))]);
  Future<void> done() async { await save(); setState(() {}); }
  Future<void> agency([Map? a]) async {
    final r = await form(context, 'এজেন্সি', ['এজেন্সির নাম', 'এজেন্সি কোড'], a == null ? null : [a['name'], a['code']]);
    if (r == null || !mounted) return;
    final list = db['agencies'] as List;
    if (r[0].isEmpty || r[1].isEmpty) return toast(context, 'নাম ও কোড দুটোই দিন');
    if (list.any((x) => x != a && x['code'] == r[1])) return toast(context, 'এই কোড আগে ব্যবহার হয়েছে');
    final period = await showDialog<String>(context: context, builder: (c) => SimpleDialog(title: const Text('বেতনের মেয়াদ'), children: [
      for (final p in periods.entries) SimpleDialogOption(onPressed: () => Navigator.pop(c, p.key), child: Text('${p.value}${(a?['period'] ?? 'month') == p.key ? '  ✓' : ''}'))]));
    if (period == null) return;
    if (a == null) { list.add(<String, dynamic>{'period': period, 'id': uid(), 'name': r[0], 'code': r[1], 'members': [], 'rates': [], 'months': {}}); }
    else { a['name'] = r[0]; a['code'] = r[1]; a['period'] = period; }
    await done();
  }

  @override
  Widget build(BuildContext context) {
    final list = db['agencies'] as List;
    if (tab > 1) return Scaffold(body: tab == 2 ? const Summary() : const Settings(), bottomNavigationBar: nav());
    return Scaffold(
      bottomNavigationBar: nav(),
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
      floatingActionButton: tab != 1 ? null : FloatingActionButton.extended(icon: const Icon(Icons.add_business), label: const Text('এজেন্সি'), onPressed: agency),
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
      for (final e in rows(a, periodKey(now, a['period'])).values) { t += total(e); p += paidAmt(e); }
      sum += t; paid += p; members += (a['members'] as List).length;
      cards.add(Card(child: InkWell(
        onTap: () async { await Navigator.push(context, MaterialPageRoute(builder: (_) => Agency(a))); setState(() {}); },
        onLongPress: () async { if (await sure(context, '${a['name']} ও তার সব হিসাব মুছবেন?')) { list.remove(a); await done(); } },
        child: Column(children: [
          ListTile(leading: const CircleAvatar(backgroundColor: blue, child: Icon(Icons.business, color: gold)),
            title: Text(a['name']), subtitle: Text('${periods[a['period'] ?? 'month']}  •  কোড: ${a['code'] ?? '-'}  •  ${a['members'].length} জন\nপরিশোধিত ${tk(p)}  •  বাকি ${tk(t - p)}'),
            trailing: IconButton(icon: const Icon(Icons.edit), onPressed: () => agency(a))),
          LinearProgressIndicator(value: t > 0 ? (p / t).clamp(0.0, 1.0) : 0, color: gold, minHeight: 6),
        ]))));
    }
    Widget stat(String title, String value, Color c) => Expanded(child: Card(color: c, child: Padding(padding: const EdgeInsets.all(14), child: Column(children: [
      Text(title, style: const TextStyle(color: Colors.white70)),
      FittedBox(child: Text(value, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold))),
    ]))));
    final trend = [for (var i = 5; i >= 0; i--) DateTime(now.year, now.month - i)].map((d) {
      final k = '${d.year}-${d.month.toString().padLeft(2, '0')}';
      var v = 0.0;
      for (final a in list) { for (final m in (a['months'] as Map).values) { for (final e in (m as Map).values) {
        for (final p in pays(e)) { if ('${p['date']}'.startsWith(k)) v += num_(p['amt']); }
      } } }
      return (k, v);
    }).toList();
    final each = [for (final a in list) ('${a['name']}', rows(a, periodKey(now, a['period'])).values.fold(0.0, (v, e) => v + total(e)))];
    Widget bars(String title, List<(String, double)> data) {
      final top = data.fold(1.0, (m, x) => x.$2 > m ? x.$2 : m);
      return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        for (final x in data) ...[const SizedBox(height: 8), Text('${x.$1}  •  ${tk(x.$2)}'),
          LinearProgressIndicator(value: (x.$2 / top).clamp(0.0, 1.0), minHeight: 12, color: gold)],
      ])));
    }
    return [
      if (tab == 0) ...[
      Card(color: blue, child: ListTile(leading: Image.asset('assets/icon.png', width: 52),
        title: const Text('চলতি মেয়াদ', style: TextStyle(color: Colors.white70)),
        subtitle: Text('মোট প্রাপ্য ${tk(sum)}', style: const TextStyle(color: gold, fontSize: 24, fontWeight: FontWeight.bold)))),
      Row(children: [stat('পরিশোধিত', tk(paid), Colors.green.shade700), stat('বাকি', tk(sum - paid), Colors.red.shade700)]),
      Row(children: [stat('এজেন্সি', '${list.length}', Colors.indigo), stat('সদস্য', '$members', Colors.teal)]),
      const SizedBox(height: 8),
      bars('গত ৬ মাসে পরিশোধ', trend),
      bars('চলতি মেয়াদে এজেন্সিভিত্তিক', each),
      ],
      if (tab == 1) ...[
      const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: Text('আমার এজেন্সি', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
      if (list.isEmpty) const Center(child: Text('নিচের বাটন চেপে প্রথম এজেন্সি যোগ করুন')),
      ...cards,
      const SizedBox(height: 80),
      ],
    ];
  }
}

class Agency extends StatefulWidget { final Map a; const Agency(this.a, {super.key}); @override State<Agency> createState() => _Agency(); }
class _Agency extends State<Agency> {
  DateTime d = DateTime.now();
  String q = '';
  bool onlyDue = false;
  String get month => periodKey(d, widget.a['period']);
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
          IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => d = shift(d, a['period'], -1))),
          Flexible(child: Text('মেয়াদ: ${periodName(month)}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 16))),
          IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => d = shift(d, a['period'], 1)))]),
        Card(child: ListTile(title: Text('মোট: ${tk(sum)}'), subtitle: Text('পরিশোধিত: ${tk(paid)}   বাকি: ${tk(sum - paid)}'))),
        Wrap(spacing: 8, children: [
          FilledButton(onPressed: () => makePdf(a['name'], '${a['code'] ?? '-'}', month, all.values.toList(), false), child: const Text('প্রাথমিক PDF')),
          FilledButton(onPressed: () => makePdf(a['name'], '${a['code'] ?? '-'}', month, all.values.toList(), true), child: const Text('পেইড PDF'))]),
        OutlinedButton.icon(icon: const Icon(Icons.verified), label: const Text('এই মেয়াদের হিসাব অনুমোদন'), onPressed: () async {
          if (!await sure(context, 'টাকা থাকা সব হিসাব অনুমোদন করে লক করবেন?')) return;
          final m = (a['months'] as Map).putIfAbsent(month, () => <String, dynamic>{});
          for (final x in all.entries) { if (total(x.value) > 0) { x.value['approved'] = true; m[x.key] = x.value; } }
          await done();
        }),
        TextField(decoration: InputDecoration(prefixIcon: const Icon(Icons.search), labelText: tr('নাম, কোড বা নম্বর')), onChanged: (v) => setState(() => q = v.toLowerCase())),
        FilterChip(label: const Text('শুধু বাকি'), selected: onlyDue, onSelected: (v) => setState(() => onlyDue = v)),
        for (final id in all.keys.where((k) => '${label(all[k]!)} ${all[k]!['phone']}'.toLowerCase().contains(q) && (!onlyDue || total(all[k]!) - paidAmt(all[k]!) > 0))) Card(child: ListTile(
          leading: CircleAvatar(backgroundColor: Colors.primaries[id.hashCode % Colors.primaries.length], foregroundColor: Colors.white,
              backgroundImage: a['photos']?[id] == null ? null : MemoryImage(base64Decode(a['photos'][id])),
              child: a['photos']?[id] != null ? null : fm.Text('${all[id]!['name']} '.characters.first)),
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
              SimpleDialogOption(onPressed: () => Navigator.pop(c, 2), child: const Text('সদস্য বাদ দিন')),
              SimpleDialogOption(onPressed: () => Navigator.pop(c, 3), child: const Text('ছবি দিন'))]));
            if (v == 3 && context.mounted) { await photo(context, a, id); setState(() {}); }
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
      decoration: InputDecoration(labelText: tr(title)), onChanged: (v) => setState(() => e[key] = v));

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
      appBar: AppBar(title: Text('${label(e)} • ${periodName(widget.month)}'), actions: [IconButton(icon: const Icon(Icons.history),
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
        for (final m in months.reversed) ListTile(title: Text(periodName(m)), subtitle: Text('পরিশোধিত ${tk(paidAmt(a['months'][m][id]))}'), trailing: Text(tk(total(a['months'][m][id])))),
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
  await renderPdf('$agency\nএজেন্সি কোড: $code\nমেয়াদ: ${periodName(month)}\n${paid ? 'চূড়ান্ত পরিশোধিত হিসাব' : 'প্রাথমিক হিসাব'}', blocks, '${agency}_${month}_${paid ? 'paid' : 'draft'}.pdf');
}

Future<void> renderPdf(String head, List<(String, double, bool)> blocks, String filename) async {
  const w = 1240.0, h = 1754.0;
  final doc = pw.Document();
  late ui.PictureRecorder rec;
  late Canvas cv;
  double y = 0;
  double text(String s, double size, bool bold, double top) {
    final t = TextPainter(text: TextSpan(text: tr(s), style: TextStyle(color: Colors.black, fontSize: size, fontWeight: bold ? FontWeight.bold : FontWeight.normal)), textDirection: TextDirection.ltr)..layout(maxWidth: w - 140);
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
      final t = TextPainter(text: TextSpan(text: tr(part), style: TextStyle(fontSize: b.$2)), textDirection: TextDirection.ltr)..layout(maxWidth: w - 140);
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
    double sum = 0, paid = 0;
    final cards = <Widget>[];
    for (final a in db['agencies']) {
      double t = 0, p = 0;
      for (final e in rows(a, periodKey(d, a['period'])).values) { t += total(e); p += paidAmt(e); }
      sum += t; paid += p;
      cards.add(Card(child: ListTile(title: Text('${a['name']} (${a['code'] ?? '-'}) • ${periodName(periodKey(d, a['period']))}'), subtitle: Text('মোট ${tk(t)}\nপরিশোধিত ${tk(p)}   বাকি ${tk(t - p)}'))));
    }
    return Scaffold(appBar: AppBar(title: const Text('মাসিক সারাংশ')), body: ListView(padding: const EdgeInsets.all(12), children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => d = DateTime(d.year, d.month - 1))),
        TextButton(child: Text(ymd(d)), onPressed: () async {
          final x = await showDatePicker(context: context, initialDate: d, firstDate: DateTime(2020), lastDate: DateTime(2100));
          if (x != null) setState(() => d = x);
        }),
        IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => d = DateTime(d.year, d.month + 1)))]),
      Text('সব এজেন্সি: ${tk(sum)}\nপরিশোধিত: ${tk(paid)}   বাকি: ${tk(sum - paid)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      FilledButton.icon(icon: const Icon(Icons.admin_panel_settings), label: const Text('অ্যাডমিন PDF'), onPressed: () => adminPdf(d)),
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
  return renderPdf('${a['name']}\nবেতন স্লিপ: ${periodName(month)}', [(d, 28, false), ('মোট প্রাপ্য: ${tk(total(e))}', 34, true), (p, 28, false)], 'slip_${e['name']}_$month.pdf');
}

Future<void> sendMessage(BuildContext c, String month, Map e, bool whatsapp) async {
  final last = pays(e).last;
  final text = '${e['name']}, ${periodName(month)} মেয়াদের ${tk(num_(last['amt']))} আপনার ${e['method']} নম্বরে পাঠানো হয়েছে। Transaction ID: ${last['trx']}';
  var n = '${e['phone']}';
  for (var i = 0; i < 10; i++) { n = n.replaceAll('০১২৩৪৫৬৭৮৯'[i], '$i'); }
  n = n.replaceAll(RegExp(r'[^0-9]'), '');
  if (n.startsWith('88')) n = n.substring(2);
  final msg = tr(text);
  final uri = Uri.parse(whatsapp ? 'https://wa.me/88$n?text=${Uri.encodeComponent(msg)}' : 'sms:$n?body=${Uri.encodeComponent(msg)}');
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
    var msg = '${periodName(month)}\n${found.length} জনের বেতন বসবে (নতুন $fresh)\nমোট ${tk(sum)}\nলক থাকায় বাদ: $skipped\nভুল সারি: ${errors.length}';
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

Future<void> adminPdf(DateTime d) {
  final blocks = <(String, double, bool)>[];
  double sum = 0, paid = 0;
  for (final a in db['agencies']) {
    blocks.add(('এজেন্সি: ${a['name']}  |  কোড: ${a['code'] ?? '-'}  |  ${periodName(periodKey(d, a['period']))}', 32, true));
    double t = 0, p = 0;
    var n = 0;
    for (final e in rows(a, periodKey(d, a['period'])).values) {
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
  return renderPdf('অ্যাডমিন রিপোর্ট (গোপনীয়)\nতারিখ: ${ymd(d)}', blocks, 'admin_${ymd(d)}.pdf');
}

class Settings extends StatefulWidget { const Settings({super.key}); @override State<Settings> createState() => _Settings(); }
class _Settings extends State<Settings> {
  bool busy = false;

  Future<void> cloud(bool upload) async {
    final r = await form(context, 'Firebase লগইন', ['Web API Key', 'Email', 'Password (সেভ হবে না)'], [sp.getString('key'), sp.getString('email'), '']);
    if (r == null || !mounted) return;
    setState(() => busy = true);
    try {
      final auth = await call('POST', 'https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=${r[0]}', {'email': r[1], 'password': r[2], 'returnSecureToken': true});
      await sp.setString('key', r[0]);
      await sp.setString('email', r[1]);
      final link = '$cloudUrl/backup.json?auth=${auth['idToken']}';
      final old = await call('GET', link);
      if (!mounted) return;
      final time = old['time'] ?? 'কিছু নেই';
      if (upload) {
        if (!await sure(context, 'ক্লাউডে আগের ব্যাকআপ: $time\nএই ফোনের ডেটা দিয়ে বদলাবেন?')) return;
        final stamp = DateTime.now().toString().substring(0, 16);
        await call('PUT', link, {'data': jsonEncode(db), 'time': stamp});
        await sp.setString('last', stamp);
        await sp.setString('refresh', auth['refreshToken']);
      } else {
        if (old['data'] == null) throw 'ক্লাউডে কোনো ডেটা নেই';
        if (!await sure(context, '$time এর ব্যাকআপ দিয়ে ফোনের ডেটা বদলাবেন?')) return;
        db = jsonDecode(old['data']);
        await sp.setString('refresh', auth['refreshToken']);
        await save();
      }
      if (mounted) toast(context, 'সম্পন্ন হয়েছে');
    } catch (e) {
      if (mounted) toast(context, 'হয়নি: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('সেটিংস')), body: ListView(children: [
    SwitchListTile(title: const Text('English'), value: english.value, onChanged: (v) { english.value = v; sp.setBool('en', v); setState(() {}); }),
    ListTile(leading: const Icon(Icons.history), title: const Text('পরিবর্তনের রেকর্ড'), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(
      appBar: AppBar(title: const Text('পরিবর্তনের রেকর্ড')),
      body: ListView(children: [for (final x in (db['log'] ?? []) as List) ListTile(title: Text('${x['m']}'), subtitle: Text('${x['t']}'))]))))),
    ListTile(leading: const Icon(Icons.lock), title: const Text('এখনই লক করুন'), onTap: () => unlocked.value = false),
    SwitchListTile(title: const Text('ডার্ক মোড'), value: dark.value, onChanged: (v) { dark.value = v; sp.setBool('dark', v); setState(() {}); }),
    ListTile(leading: const Icon(Icons.cloud_upload), title: const Text('ক্লাউডে ব্যাকআপ রাখুন'), enabled: !busy, onTap: () => cloud(true)),
    ListTile(leading: const Icon(Icons.cloud_download), title: const Text('ক্লাউড থেকে ফিরিয়ে আনুন'), enabled: !busy, onTap: () => cloud(false)),
    if (busy) const LinearProgressIndicator(),
    ListTile(leading: const Icon(Icons.sync), title: Text(sp.getString('refresh') == null ? 'অটো ব্যাকআপ: বন্ধ (একবার ব্যাকআপ রাখলে চালু হবে)' : 'অটো ব্যাকআপ: চালু'),
      subtitle: Text('শেষ ব্যাকআপ: ${sp.getString('last') ?? 'এখনো হয়নি'}')),
  ]));
}

final english = ValueNotifier(false);
const words = <String, String>{
  'বেতনের মেয়াদ': 'Pay period',
  'চলতি মেয়াদ': 'Current period',
  'মেয়াদ:': 'Period:',
  ' মেয়াদের ': ' period: ',
  '৭ দিন': '7 days',
  '১৫ দিন': '15 days',
  'মাসিক': 'Monthly',
  '৩ মাস': '3 months',
  '১ বছর': '1 year',
  'গত ৬ মাসে পরিশোধ': 'Paid in last 6 months',
  'চলতি মেয়াদে এজেন্সিভিত্তিক': 'Current period by agency',
  'এই মেয়াদের হিসাব অনুমোদন': 'Approve this period',
  'আপনার ডিভাইস আইডি': 'Your device ID',
  'আইডি কপি করুন': 'Copy ID',
  'অনুমোদন যাচাই করুন': 'Check approval',
  'এই ফোন এখনো অনুমোদিত নয়। ইন্টারনেট চালু রাখুন।': 'This phone is not approved yet. Keep internet on.',
  'রেজিস্টার করুন': 'Register',
  'লগইন': 'Log in',
  'ইউজার নাম': 'Username',
  'পাসওয়ার্ড (কমপক্ষে ৬ অক্ষর)': 'Password (at least 6 characters)',
  'পাসওয়ার্ড আবার দিন': 'Repeat password',
  'গোপন রিকভারি শব্দ': 'Secret recovery word',
  'পাসওয়ার্ড ভুলে গেছেন?': 'Forgot password?',
  'সব ঘর ঠিকভাবে পূরণ করুন': 'Fill in all fields correctly',
  'তথ্য সঠিক নয়': 'Wrong details',
  '৩০ সেকেন্ড পরে চেষ্টা করুন': 'Try again after 30 seconds',
  'এখনই লক করুন': 'Lock now',
  'হোম': 'Home',
  'এজেন্সি': 'Agency',
  'রিপোর্ট': 'Reports',
  'সেটিংস': 'Settings',
  'বাতিল': 'Cancel',
  'ঠিক আছে': 'OK',
  'না': 'No',
  'হ্যাঁ': 'Yes',
  'নাম': 'Name',
  'টাকা': 'Amount',
  'তারিখ': 'Date',
  'নোট': 'Note',
  'বোনাস': 'Bonus',
  'কর্তন': 'Deduction',
  'শতাংশ': 'Percent',
  'সদস্য': 'Member',
  'ডার্ক মোড': 'Dark mode',
  'ম্যানুয়াল': 'Manual',
  'অটোমেটিক': 'Automatic',
  'পরিশোধিত': 'Paid',
  'বাকি': 'Due',
  'অগ্রিম': 'Advance',
  'এখন না': 'Not now',
  'অগ্রিম দিন': 'Give advance',
  'ছবি দিন': 'Set photo',
  'ব্যাকআপ ফাইল পাঠান': 'Share backup file',
  'ফাইল থেকে রিস্টোর': 'Restore from file',
  'মাসিক সারাংশ': 'Monthly summary',
  'এজেন্সির নাম': 'Agency name',
  'এজেন্সি কোড': 'Agency code',
  'নতুন এজেন্সি': 'New agency',
  'আমার এজেন্সি': 'My agencies',
  'সদস্য কোড': 'Member code',
  'মোবাইল নম্বর': 'Mobile number',
  'মাধ্যম (বিকাশ/নগদ)': 'Method (bKash/Nagad)',
  'নির্দিষ্ট বেতন (না থাকলে ০)': 'Fixed salary (0 if none)',
  'নির্দিষ্ট বেতন': 'Fixed salary',
  'মোট বেতন': 'Total salary',
  'সদস্যের তথ্য বদলান': 'Edit member',
  'সদস্য বাদ দিন': 'Remove member',
  'বাদ দেবেন?': 'Remove?',
  'প্রাথমিক PDF': 'Draft PDF',
  'পেইড PDF': 'Paid PDF',
  'অ্যাডমিন PDF': 'Admin PDF',
  'বেতন স্লিপ PDF': 'Payslip PDF',
  'এই মাসের হিসাব অনুমোদন': 'Approve this month',
  'টাকা থাকা সব হিসাব অনুমোদন করে লক করবেন?': 'Approve and lock all entries with amounts?',
  'শুধু বাকি': 'Due only',
  'নাম, কোড বা নম্বর': 'Name, code or number',
  'সেভ করুন': 'Save',
  'টাকা পরিশোধ (পুরো বা আংশিক)': 'Pay (full or partial)',
  'অনুমোদন বাতিল': 'Cancel approval',
  'সব পেমেন্ট বাতিল': 'Cancel all payments',
  'লক খুলবেন?': 'Unlock?',
  'টাকার পরিমাণ': 'Amount',
  '+ প্রতি কাজ': '+ Per task',
  '+ শতকরা': '+ Percentage',
  'কাজ ও রেট': 'Work and rates',
  'কাজের নাম': 'Work name',
  'ক্যাশ আউট চার্জ, প্রতি হাজারে (না দিলে ০)': 'Cash-out charge per 1000 (0 if none)',
  'অটো ব্যাকআপ: চালু': 'Auto backup: on',
  'অটো ব্যাকআপ: বন্ধ (একবার ব্যাকআপ রাখলে চালু হবে)': 'Auto backup: off (upload once to enable)',
  'ক্লাউডে ব্যাকআপ রাখুন': 'Back up to cloud',
  'ক্লাউড থেকে ফিরিয়ে আনুন': 'Restore from cloud',
  'পরিবর্তনের রেকর্ড': 'Change history',
  'Excel/CSV ফাইল আপলোড': 'Upload Excel/CSV',
  'নমুনা Excel ফাইল নিন': 'Get sample Excel',
  'সদস্যকে মেসেজ পাঠাবেন?': 'Send a message to the member?',
  'WhatsApp মেসেজ': 'WhatsApp message',
  'এখনো হয়নি': 'Never',
  'গত ৬ মাসের খরচ': 'Last 6 months',
  'এই মাসে এজেন্সিভিত্তিক': 'This month by agency',
  'বিকাশ': 'bKash',
  'নগদ': 'Nagad',
  'মোট এজেন্সি:': 'Agencies:',
  'মোট প্রাপ্য টাকা': 'Total payable',
  'মোট প্রাপ্য': 'Total payable',
  'সর্বমোট পরিশোধিত': 'Grand total paid',
  'সর্বমোট প্রাপ্য': 'Grand total payable',
  'সর্বমোট ': 'Grand total ',
  'এজেন্সি মোট': 'Agency total',
  'সব এজেন্সি:': 'All agencies:',
  'মোট:': 'Total:',
  'মোট দেওয়া:': 'Total given:',
  'পরিশোধিত:': 'Paid:',
  'বাকি:': 'Due:',
  'পরিশোধিত ': 'Paid ',
  '  •  বাকি ': '  •  Due ',
  '   বাকি ': '   Due ',
  '  |  বাকি ': '  |  Due ',
  '\nবাকি ': '\nDue ',
  'মাস:': 'Month:',
  ' মাস\n': ' month\n',
  'কোড:': 'Code:',
  ' জন সদস্য': ' members',
  ' জন\n': ' members\n',
  'সদস্য:': 'Member:',
  'বেতন স্লিপ:': 'Payslip:',
  'বেতন আপলোড:': 'Salary upload:',
  'বেতন ': 'Salary ',
  'বোনাস:': 'Bonus:',
  'কর্তন:': 'Deduction:',
  'অগ্রিম কর্তন': 'Advance deducted',
  'অগ্রিম বাকি:': 'Advance due:',
  'অগ্রিম ': 'Advance ',
  'ক্যাশ আউট চার্জ (হাজারে):': 'Cash-out charge (per 1000):',
  'চূড়ান্ত পরিশোধিত হিসাব': 'Final paid statement',
  'প্রাথমিক হিসাব': 'Draft statement',
  'অ্যাডমিন রিপোর্ট (গোপনীয়)': 'Admin report (confidential)',
  'স্ট্যাটাস:': 'Status:',
  'আংশিক পরিশোধ': 'Partly paid',
  'পরিশোধ': 'Paid',
  'হিসাব নেই': 'No entry',
  '✅ পেইড': '✅ Paid',
  '◐ আংশিক, বাকি ': '◐ Partial, due ',
  '☑ অনুমোদিত': '☑ Approved',
  '⏳ বাকি': '⏳ Due',
  'বাকি টাকা কপি:': 'Copy due amount:',
  'কপি হয়েছে:': 'Copied:',
  'শেষ ব্যাকআপ:': 'Last backup:',
  ' নম্বরে টাকা': ' payment',
  ' মাসের ': ' month: ',
  ' আপনার ': ' sent to your ',
  ' নম্বরে পাঠানো হয়েছে।': ' number.',
  ' যোগ হয়েছে': ' added',
  ' মোছা হয়েছে': ' removed',
  ' বদলানো হয়েছে': ' changed',
  ' অনুমোদিত': ' approved'
};
// Short words are replaced only when they are the whole string, so member names stay as typed.
final phrases = words.keys.where((k) => k.length >= 10 || k.contains(' ') || k.contains(':')).toList()..sort((a, b) => b.length - a.length);
String tr(String s) {
  if (!english.value) return s;
  if (words.containsKey(s)) return words[s]!;
  for (final k in phrases) { s = s.replaceAll(k, words[k]!); }
  return s;
}

class Text extends StatelessWidget {
  final String data; final TextStyle? style; final TextAlign? textAlign;
  const Text(this.data, {super.key, this.style, this.textAlign});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(valueListenable: english,
      builder: (_, __, ___) => fm.Text(tr(data), style: style, textAlign: textAlign));
}

Future<void> photo(BuildContext c, Map a, String id) async {
  try {
    final f = await openFile(acceptedTypeGroups: [XTypeGroup(label: 'image', mimeTypes: ['image/*'])]);
    if (f == null) return;
    final codec = await ui.instantiateImageCodec(await f.readAsBytes(), targetWidth: 128);
    final png = (await (await codec.getNextFrame()).image.toByteData(format: ui.ImageByteFormat.png))!;
    a['photos'] = {...?a['photos'], id: base64Encode(png.buffer.asUint8List())};
    await save();
  } catch (_) {
    if (c.mounted) toast(c, 'ছবি নেওয়া যায়নি');
  }
}

List<String> diff(Map before, Map after) {
  final out = <String>[];
  Map byId(List? l) => {for (final x in l ?? []) x['id']: x};
  final old = byId(before['agencies']), now = byId(after['agencies']);
  for (final id in old.keys) { if (!now.containsKey(id)) out.add('${old[id]['name']} মোছা হয়েছে'); }
  for (final a in now.values) {
    final o = old[a['id']];
    if (o == null) { out.add('${a['name']} যোগ হয়েছে'); continue; }
    final om = byId(o['members']), nm = byId(a['members']);
    for (final id in om.keys) { if (!nm.containsKey(id)) out.add('${a['name']}: ${om[id]['name']} মোছা হয়েছে'); }
    for (final m in nm.values) {
      final p = om[m['id']];
      if (p == null) { out.add('${a['name']}: ${m['name']} যোগ হয়েছে'); }
      else if (['name', 'code', 'phone', 'method', 'fixed'].any((k) => p[k] != m[k])) { out.add('${a['name']}: ${m['name']} (${p['phone']} → ${m['phone']}) বদলানো হয়েছে'); }
    }
    for (final month in (a['months'] as Map).keys) {
      for (final x in (a['months'][month] as Map).entries) {
        final e = x.value, p = o['months']?[month]?[x.key];
        String state(Map v) => '${tk(total(v))} / ${tk(paidAmt(v))}${v['approved'] == true ? ' অনুমোদিত' : ''}';
        if (p == null || state(p) != state(e)) out.add('${a['name']}: ${e['name']} $month: ${p == null ? '' : '${state(p)} → '}${state(e)}');
      }
    }
    if ('${o['advances']}' != '${a['advances']}') out.add('${a['name']}: অগ্রিম বদলানো হয়েছে');
  }
  return out;
}

final unlocked = ValueNotifier(false);
String hashed(String value, String salt) {
  var h = utf8.encode('$salt:$value');
  for (var i = 0; i < 20000; i++) { h = Uint8List.fromList(sha256.convert(h).bytes); }
  return base64Encode(h);
}

// Covers the whole app until login. The pages underneath keep their state.
class Lock extends StatefulWidget { final Widget child; const Lock(this.child, {super.key}); @override State<Lock> createState() => _Lock(); }
class _Lock extends State<Lock> {
  late final AppLifecycleListener life;
  DateTime? left;
  @override
  void initState() {
    super.initState();
    life = AppLifecycleListener(onStateChange: (state) {
      if (state == AppLifecycleState.paused) left = DateTime.now();
      if (state == AppLifecycleState.resumed && left != null) {
        if (DateTime.now().difference(left!).inSeconds > 300) unlocked.value = false;
        left = null;
      }
    });
  }
  @override
  void dispose() { life.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(valueListenable: unlocked, builder: (_, open, __) => Stack(children: [
    Offstage(offstage: !open, child: widget.child),
    if (!open) Overlay(initialEntries: [OverlayEntry(builder: (_) => const Gate())]),
  ]));
}

class Gate extends StatefulWidget { const Gate({super.key}); @override State<Gate> createState() => _Gate(); }
class _Gate extends State<Gate> {
  final t = List.generate(4, (_) => TextEditingController());
  bool reset = false;
  String message = '';
  int wrong = 0;
  DateTime until = DateTime(2000);
  bool? allowed;

  @override
  void initState() { super.initState(); check(); }

  String get device {
    var id = sp.getString('device');
    if (id == null) {
      const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
      id = List.generate(12, (_) => chars[Random.secure().nextInt(chars.length)]).join();
      sp.setString('device', id);
    }
    return id;
  }

  // Only the value true at devices/<id> in the database lets this phone in.
  Future<void> check() async {
    setState(() => allowed = null);
    bool result;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final q = await client.getUrl(Uri.parse('$cloudUrl/devices/$device.json'));
      final r = await q.close().timeout(const Duration(seconds: 10));
      final body = await r.transform(utf8.decoder).join();
      if (r.statusCode != 200) throw body;
      result = jsonDecode(body) == true;
      await sp.setBool('ok', result);
      if (result) await sp.setString('okAt', DateTime.now().toIso8601String());
    } catch (_) {
      // offline: an approved phone keeps working for 7 days after the last successful check
      final at = DateTime.tryParse(sp.getString('okAt') ?? '');
      result = sp.getBool('ok') == true && at != null && DateTime.now().difference(at).inDays < 7;
    } finally {
      client.close();
    }
    if (mounted) setState(() => allowed = result);
  }

  Future<void> submit() async {
    final saved = sp.getString('pass'), salt = sp.getString('salt') ?? '';
    final name = t[0].text.trim(), pass = t[1].text, again = t[2].text, word = t[3].text.trim().toLowerCase();
    if (DateTime.now().isBefore(until)) return setState(() => message = '৩০ সেকেন্ড পরে চেষ্টা করুন');
    var ok = false;
    if (saved == null || reset) {
      final valid = name.isNotEmpty && pass.length >= 6 && pass == again && word.length >= 4;
      if (!valid) return setState(() => message = 'সব ঘর ঠিকভাবে পূরণ করুন');
      ok = saved == null || (name == sp.getString('user') && hashed(word, salt) == sp.getString('word'));
      if (ok) {
        final fresh = base64Encode(List.generate(16, (_) => Random.secure().nextInt(256)));
        await sp.setString('salt', fresh);
        await sp.setString('user', name);
        await sp.setString('pass', hashed(pass, fresh));
        await sp.setString('word', hashed(word, fresh));
      }
    } else {
      ok = name == sp.getString('user') && hashed(pass, salt) == saved;
    }
    if (ok) { unlocked.value = true; return; }
    if (++wrong >= 5) { wrong = 0; until = DateTime.now().add(const Duration(seconds: 30)); }
    if (mounted) setState(() => message = 'তথ্য সঠিক নয়');
  }

  Widget box(int i, String title) => TextField(controller: t[i], obscureText: i > 0, decoration: InputDecoration(labelText: tr(title)));

  @override
  Widget build(BuildContext context) {
    if (allowed == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (allowed == false) {
      return Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(28), children: [
        Image.asset('assets/icon.png', height: 120),
        const SizedBox(height: 24),
        const Text('আপনার ডিভাইস আইডি', textAlign: TextAlign.center),
        SelectableText(device, textAlign: TextAlign.center, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
        TextButton.icon(icon: const Icon(Icons.copy), label: const Text('আইডি কপি করুন'), onPressed: () => Clipboard.setData(ClipboardData(text: device))),
        const Text('এই ফোন এখনো অনুমোদিত নয়। ইন্টারনেট চালু রাখুন।', textAlign: TextAlign.center),
        const SizedBox(height: 16),
        FilledButton(onPressed: check, child: const Text('অনুমোদন যাচাই করুন')),
      ])));
    }
    final register = sp.getString('pass') == null || reset;
    return Scaffold(body: SafeArea(child: ListView(padding: const EdgeInsets.all(28), children: [
      Image.asset('assets/icon.png', height: 120),
      const SizedBox(height: 16),
      const Text('Agency Management', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
      box(0, 'ইউজার নাম'), box(1, 'পাসওয়ার্ড (কমপক্ষে ৬ অক্ষর)'),
      if (register) ...[box(2, 'পাসওয়ার্ড আবার দিন'), box(3, 'গোপন রিকভারি শব্দ')],
      const SizedBox(height: 16),
      Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
      FilledButton(onPressed: submit, child: Text(register ? 'রেজিস্টার করুন' : 'লগইন')),
      if (!register) TextButton(onPressed: () => setState(() { reset = true; message = ''; }), child: const Text('পাসওয়ার্ড ভুলে গেছেন?')),
    ])));
  }
}
