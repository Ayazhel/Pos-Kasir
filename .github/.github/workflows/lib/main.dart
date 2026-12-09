import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

final rp = NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

// ---------- Database ----------
class Db {
  static Database? _db;
  static Future<Database> get db async => _db ??= await openDatabase(
        join(await getDatabasesPath(), 'pos.db'),
        version: 1,
        onCreate: (d, _) async {
          await d.execute('CREATE TABLE produk(id INTEGER PRIMARY KEY AUTOINCREMENT, nama TEXT, harga INTEGER, stok INTEGER, barcode TEXT)');
          await d.execute('CREATE TABLE transaksi(id INTEGER PRIMARY KEY AUTOINCREMENT, waktu TEXT, total INTEGER, bayar INTEGER, synced INTEGER DEFAULT 0)');
          await d.execute('CREATE TABLE item(id INTEGER PRIMARY KEY AUTOINCREMENT, trx_id INTEGER, produk_id INTEGER, nama TEXT, harga INTEGER, qty INTEGER)');
        },
      );
  static Future<List<Map<String, dynamic>>> produk() async =>
      (await db).query('produk', orderBy: 'nama');
  static Future<void> simpanProduk(String n, int h, int s, String b) async =>
      (await db).insert('produk', {'nama': n, 'harga': h, 'stok': s, 'barcode': b});
  static Future<void> hapusProduk(int id) async =>
      (await db).delete('produk', where: 'id=?', whereArgs: [id]);

  static Future<int> simpanTransaksi(List<CartItem> cart, int total, int uang) async {
    final d = await db;
    return d.transaction((t) async {
      final id = await t.insert('transaksi', {
        'waktu': DateTime.now().toIso8601String(), 'total': total, 'bayar': uang});
      for (final c in cart) {
        await t.insert('item', {'trx_id': id, 'produk_id': c.id, 'nama': c.nama, 'harga': c.harga, 'qty': c.qty});
        await t.rawUpdate('UPDATE produk SET stok = stok - ? WHERE id=?', [c.qty, c.id]);
      }
      return id;
    });
  }

  static Future<Map<String, int>> laporanHariIni() async {
    final hari = DateTime.now().toIso8601String().substring(0, 10);
    final r = await (await db).rawQuery(
        "SELECT COUNT(*) c, COALESCE(SUM(total),0) s FROM transaksi WHERE waktu LIKE ?", ['$hari%']);
    return {'jumlah': r.first['c'] as int, 'omzet': r.first['s'] as int};
  }
}

class CartItem {
  final int id; final String nama; final int harga; int qty;
  CartItem(this.id, this.nama, this.harga, this.qty);
}

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext c) => MaterialApp(
        title: 'POS Kasir',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
        home: const Home(),
      );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  @override
  Widget build(BuildContext c) => Scaffold(
        body: SafeArea(child: [const KasirPage(), const ProdukPage(), const LaporanPage()][tab]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) => setState(() => tab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.point_of_sale), label: 'Kasir'),
            NavigationDestination(icon: Icon(Icons.inventory_2), label: 'Produk'),
            NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Laporan'),
          ],
        ),
      );
}

// ---------- Halaman Kasir ----------
class KasirPage extends StatefulWidget {
  const KasirPage({super.key});
  @override
  State<KasirPage> createState() => _KasirPageState();
}

class _KasirPageState extends State<KasirPage> {
  List<Map<String, dynamic>> semua = [];
  final cart = <CartItem>[];
  String cari = '';

  @override
  void initState() { super.initState(); muat(); }
  Future<void> muat() async { semua = await Db.produk(); if (mounted) setState(() {}); }

  int get total => cart.fold(0, (s, c) => s + c.harga * c.qty);

  void tambah(Map<String, dynamic> p) {
    final ada = cart.where((c) => c.id == p['id']);
    final qtyAda = ada.isEmpty ? 0 : ada.first.qty;
    if (qtyAda >= (p['stok'] as int)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Stok habis')));
      return;
    }
    setState(() {
      if (ada.isEmpty) {
        cart.add(CartItem(p['id'], p['nama'], p['harga'], 1));
      } else {
        ada.first.qty++;
      }
    });
  }

  Future<void> bayar() async {
    final ctl = TextEditingController();
    final uang = await showDialog<int>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Total ${rp.format(total)}'),
        content: TextField(
            controller: ctl, keyboardType: TextInputType.number, autofocus: true,
            decoration: const InputDecoration(labelText: 'Uang diterima')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, total), child: const Text('Uang pas')),
          FilledButton(onPressed: () => Navigator.pop(context, int.tryParse(ctl.text)), child: const Text('Bayar')),
        ],
      ),
    );
    if (uang == null || uang < total) return;
    await Db.simpanTransaksi(cart, total, uang);
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Transaksi berhasil'),
        content: Text('Kembalian: ${rp.format(uang - total)}'),
        actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ),
    );
    cart.clear();
    await muat();
  }

  @override
  Widget build(BuildContext c) {
    final tampil = semua.where((p) =>
        '${p['nama']} ${p['barcode']}'.toLowerCase().contains(cari.toLowerCase())).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(8),
        child: TextField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cari nama / barcode', border: OutlineInputBorder()),
          onChanged: (v) => setState(() => cari = v),
        ),
      ),
      Expanded(
        flex: 3,
        child: tampil.isEmpty
            ? const Center(child: Text('Belum ada produk. Tambah di tab Produk.'))
            : ListView(children: [
                for (final p in tampil)
                  ListTile(
                    title: Text(p['nama']),
                    subtitle: Text('${rp.format(p['harga'])} - stok ${p['stok']}'),
                    trailing: const Icon(Icons.add_circle_outline),
                    onTap: () => tambah(p),
                  )
              ]),
      ),
      const Divider(height: 1),
      Expanded(
        flex: 2,
        child: ListView(children: [
          for (final it in cart)
            ListTile(
              dense: true,
              title: Text(it.nama),
              subtitle: Text('${it.qty} x ${rp.format(it.harga)}'),
              trailing: IconButton(
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: () => setState(() {
                  it.qty--;
                  if (it.qty <= 0) cart.remove(it);
                }),
              ),
            )
        ]),
      ),
      Padding(
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          Expanded(child: Text(rp.format(total), style: Theme.of(c).textTheme.headlineSmall)),
          FilledButton.icon(
            onPressed: cart.isEmpty ? null : bayar,
            icon: const Icon(Icons.payments), label: const Text('Bayar')),
        ]),
      ),
    ]);
  }
}

// ---------- Halaman Produk ----------
class ProdukPage extends StatefulWidget {
  const ProdukPage({super.key});
  @override
  State<ProdukPage> createState() => _ProdukPageState();
}

class _ProdukPageState extends State<ProdukPage> {
  List<Map<String, dynamic>> data = [];
  @override
  void initState() { super.initState(); muat(); }
  Future<void> muat() async { data = await Db.produk(); if (mounted) setState(() {}); }

  Future<void> form() async {
    final n = TextEditingController(), h = TextEditingController(),
        s = TextEditingController(), b = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Produk baru'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: n, decoration: const InputDecoration(labelText: 'Nama')),
            TextField(controller: h, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Harga')),
            TextField(controller: s, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Stok')),
            TextField(controller: b, decoration: const InputDecoration(labelText: 'Barcode (opsional)')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Simpan')),
        ],
      ),
    );
    if (ok == true && n.text.isNotEmpty) {
      await Db.simpanProduk(n.text, int.tryParse(h.text) ?? 0, int.tryParse(s.text) ?? 0, b.text);
      muat();
    }
  }

  @override
  Widget build(BuildContext c) => Scaffold(
        floatingActionButton: FloatingActionButton(onPressed: form, child: const Icon(Icons.add)),
        body: ListView(children: [
          for (final p in data)
            Dismissible(
              key: ValueKey(p['id']),
              background: Container(color: Colors.red),
              onDismissed: (_) async { await Db.hapusProduk(p['id']); muat(); },
              child: ListTile(
                title: Text(p['nama']),
                subtitle: Text('${rp.format(p['harga'])} - stok ${p['stok']}'),
              ),
            )
        ]),
      );
}

// ---------- Halaman Laporan ----------
class LaporanPage extends StatelessWidget {
  const LaporanPage({super.key});
  @override
  Widget build(BuildContext c) => FutureBuilder<Map<String, int>>(
        future: Db.laporanHariIni(),
        builder: (_, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          return Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Penjualan hari ini'),
              Text(rp.format(s.data!['omzet']), style: Theme.of(c).textTheme.displaySmall),
              Text('${s.data!['jumlah']} transaksi'),
            ]),
          );
        },
      );
}
