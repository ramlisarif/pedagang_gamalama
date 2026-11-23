import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import '../models/pedagang_model.dart';
import '../services/pedagang_service.dart';

class MapRuteScreen extends StatefulWidget {
  final PedagangModel pedagang;
  final Position? userPosition;

  const MapRuteScreen({super.key, required this.pedagang, this.userPosition});

  @override
  State<MapRuteScreen> createState() => _MapRuteScreenState();
}

class _MapRuteScreenState extends State<MapRuteScreen> {
  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();
  final PedagangService _service = PedagangService();

  List<PedagangModel> _allPedagang = [];
  List<PedagangModel> _filteredPedagang = [];
  PedagangModel? _selectedPedagang;

  // Indeks Pilihan Layer (0 = Satelit, 1 = Standar, 2 = Dark Mode)
  int _currentLayerIndex = 0;

  // Status Izin Utama & Lokasi Pengguna
  bool _isLocationGranted = false;
  LatLng? _currentUserLocation;

  bool _isLoadingData = false;
  bool _showSearchResults = false;

  @override
  void initState() {
    super.initState();
    // Langsung tanyakan izin akses lokasi saat masuk ke halaman
    _checkAndRequestPermission();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // 1. LOGIKA KONFIRMASI IZIN UTAMA
  Future<void> _checkAndRequestPermission() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      _lockAllLocationFeatures();
      return;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    // JIKA TIDAK DIIZINKAN (Denied / DeniedForever) -> Kosongkan & blokir semua deteksi lokasi
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      _lockAllLocationFeatures();
      return;
    }

    // JIKA DIIZINKAN -> Aktifkan semua fitur lokasi & pencarian
    if (permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always) {
      if (mounted) {
        setState(() {
          _isLocationGranted = true;
          _selectedPedagang = widget.pedagang;
          _searchController.text = widget.pedagang.nama;
          _showSearchResults = true;
        });
      }

      // Deteksi lokasi pengguna
      try {
        Position pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
        );
        if (mounted && _isLocationGranted) {
          setState(() {
            _currentUserLocation = LatLng(pos.latitude, pos.longitude);
          });
        }
      } catch (_) {}

      // Muat seluruh data lokasi pedagang
      await _loadData();
    }
  }

  // Mengunci total semua data dan deteksi lokasi jika pengguna menolak izin
  void _lockAllLocationFeatures() {
    if (!mounted) return;
    setState(() {
      _isLocationGranted = false;
      _currentUserLocation = null;
      _selectedPedagang = null;
      _allPedagang = [];
      _filteredPedagang = [];
      _showSearchResults = false;
      _isLoadingData = false;
    });
  }

  String? _getImageAssetPath(String namePedagang) {
    final name = namePedagang.toLowerCase();

    if (name.contains('rempah')) {
      return 'assets/pedagang rempah barito.jpeg';
    } else if (name.contains('baju')) {
      return 'assets/pedagang baju barito.jpeg';
    } else if (name.contains('electronic') || name.contains('giga')) {
      return 'assets/gigacom.jpeg';
    } else if (name.contains('pakaian')) {
      return 'assets/pedagangpakaian.jpeg';
    } else if (name.contains('pertokoan') && name.contains('garuda')) {
      return 'assets/garudaelok.jpeg';
    } else if (name.contains('ruko sinar jaya')) {
      return 'assets/rukosinarjaya.jpeg';
    } else if (name.contains('depo mart')) {
      return 'assets/depomart.jpeg';
    } else if (name.contains('pertokoan') && name.contains('makmur')) {
      return 'assets/makmur.jpeg';
    } else if (name.contains('buah')) {
      return 'assets/pedagangbuah.jpeg';
    } else if (name.contains('sembako')) {
      return 'assets/pedagangsembako.jpeg';
    } else if (name.contains('ikan')) {
      return 'assets/pedagangikan.jpeg';
    }

    return null;
  }

  Future<void> _loadData() async {
    // Jangan muat data lokasi jika izin ditolak
    if (!_isLocationGranted) return;

    setState(() => _isLoadingData = true);
    List<PedagangModel> list = await _service.searchPedagang('');

    if (mounted && _isLocationGranted) {
      setState(() {
        _allPedagang = list;
        _filteredPedagang = list;
        _isLoadingData = false;
      });
    }
  }

  void _onSearchChanged(String query) {
    // JIKA TIDAK DIIZINKAN: Pencarian lokasi tidak akan mendeteksi/menampilkan apa-apa
    if (!_isLocationGranted) {
      setState(() {
        _filteredPedagang = [];
        _showSearchResults = true;
      });
      return;
    }

    // JIKA DIIZINKAN: Filter lokasi seperti biasa
    setState(() {
      _showSearchResults = true;
      if (query.isEmpty) {
        _filteredPedagang = _allPedagang;
      } else {
        _filteredPedagang = _allPedagang
            .where((p) => p.nama.toLowerCase().contains(query.toLowerCase()))
            .toList();
      }
    });
  }

  void _selectPedagang(PedagangModel pedagang) {
    if (!_isLocationGranted) return;

    setState(() {
      _selectedPedagang = pedagang;
      _searchController.text = pedagang.nama;
      _showSearchResults = false;
    });

    _mapController.move(LatLng(pedagang.latitude, pedagang.longitude), 17.5);
  }

  Widget _buildFallbackIcon() {
    return Container(
      width: 45,
      height: 45,
      decoration: BoxDecoration(
        color: Colors.teal.shade50,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        Icons.storefront_rounded,
        color: Colors.teal.shade700,
        size: 24,
      ),
    );
  }

  String _getTileUrl() {
    if (_currentLayerIndex == 0) {
      return 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
    } else if (_currentLayerIndex == 1) {
      return 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
    } else {
      return 'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}{r}.png';
    }
  }

  @override
  Widget build(BuildContext context) {
    // Jika diizinkan fokus ke pedagang/user, jika ditolak tampilkan koordinat netral (Ternate umum)
    final centerLatLng = (_isLocationGranted && _selectedPedagang != null)
        ? LatLng(_selectedPedagang!.latitude, _selectedPedagang!.longitude)
        : const LatLng(0.7887, 127.3873);

    return Scaffold(
      body: Stack(
        children: [
          // 1. BASE MAP
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: centerLatLng,
              initialZoom: 15.5,
              minZoom: 3.0,
              maxZoom: 19.0,
            ),
            children: [
              TileLayer(
                urlTemplate: _getTileUrl(),
                userAgentPackageName: 'com.example.rosma_info2',
                maxZoom: 19.0,
                maxNativeZoom: _currentLayerIndex == 0 ? 17 : 19,
              ),
              // MARKER LAYER: Hanya muncul jika izin lokasi DIIZINKAN
              if (_isLocationGranted)
                MarkerLayer(
                  markers: [
                    ..._filteredPedagang.map((pedagang) {
                      final isSelected = pedagang.id == _selectedPedagang?.id;
                      final String? imagePath = _getImageAssetPath(
                        pedagang.nama,
                      );

                      return Marker(
                        point: LatLng(pedagang.latitude, pedagang.longitude),
                        width: 60,
                        height: 100,
                        alignment: Alignment.topCenter,
                        child: GestureDetector(
                          onTap: () => _selectPedagang(pedagang),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: isSelected ? 46 : 36,
                                height: isSelected ? 46 : 36,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: isSelected
                                        ? Colors.redAccent
                                        : Colors.teal.shade700,
                                    width: 2.5,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Colors.black26,
                                      blurRadius: 4,
                                      offset: Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: ClipOval(
                                  child: imagePath != null
                                      ? Image.asset(
                                          imagePath,
                                          fit: BoxFit.cover,
                                          errorBuilder:
                                              (context, error, stackTrace) {
                                                return const Icon(
                                                  Icons.store,
                                                  size: 18,
                                                );
                                              },
                                        )
                                      : const Icon(Icons.store, size: 18),
                                ),
                              ),
                              const SizedBox(height: 2),
                              Icon(
                                Icons.location_on,
                                color: isSelected
                                    ? Colors.redAccent
                                    : Colors.red.shade400,
                                size: isSelected ? 36 : 30,
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                    // Titik posisi pengguna saat ini
                    if (_currentUserLocation != null)
                      Marker(
                        point: _currentUserLocation!,
                        width: 40,
                        height: 40,
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.blue.withOpacity(0.25),
                          ),
                          child: Center(
                            child: Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.blueAccent.shade700,
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),

          // 2. FLOATING SEARCH BAR
          Positioned(
            top: MediaQuery.of(context).padding.top + 12,
            left: 16,
            right: 16,
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(30),
                border: Border.all(color: const Color(0xFF3B82F6), width: 1.5),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black12,
                    blurRadius: 10,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back, color: Colors.black87),
                    onPressed: () => Navigator.pop(context),
                  ),
                  const Icon(Icons.search, color: Colors.grey),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: _onSearchChanged,
                      onTap: () {
                        setState(() {
                          _showSearchResults = true;
                        });
                      },
                      decoration: const InputDecoration(
                        hintText: 'Cari Toko / Pasar...',
                        border: InputBorder.none,
                        isDense: true,
                      ),
                    ),
                  ),
                  if (_searchController.text.isNotEmpty)
                    IconButton(
                      icon: const Icon(
                        Icons.cancel,
                        color: Colors.grey,
                        size: 20,
                      ),
                      onPressed: () {
                        _searchController.clear();
                        _onSearchChanged('');
                      },
                    ),
                ],
              ),
            ),
          ),

          // 3. FLOATING HASIL PENCARIAN CARD
          if (_showSearchResults)
            Positioned(
              top: MediaQuery.of(context).padding.top + 76,
              left: 16,
              right: 16,
              child: Container(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.38,
                ),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black12,
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isLocationGranted
                          ? 'Hasil pencarian (${_filteredPedagang.length})'
                          : 'Hasil pencarian (0)',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade600,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Flexible(
                      child: !_isLocationGranted
                          ? const Padding(
                              padding: EdgeInsets.all(16.0),
                              child: Text(
                                'Izin lokasi tidak aktif. Lokasi tidak terdeteksi.',
                                style: TextStyle(color: Colors.grey),
                              ),
                            )
                          : _isLoadingData
                          ? const Center(
                              child: Padding(
                                padding: EdgeInsets.all(20.0),
                                child: CircularProgressIndicator(),
                              ),
                            )
                          : _filteredPedagang.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.all(16.0),
                              child: Text('Pedagang tidak ditemukan'),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              itemCount: _filteredPedagang.length,
                              separatorBuilder: (_, __) => const Divider(
                                height: 1,
                                color: Color(0xFFF1F5F9),
                              ),
                              itemBuilder: (context, index) {
                                final item = _filteredPedagang[index];
                                final isSelected =
                                    item.id == _selectedPedagang?.id;
                                final String? imagePath = _getImageAssetPath(
                                  item.nama,
                                );

                                return InkWell(
                                  onTap: () => _selectPedagang(item),
                                  borderRadius: BorderRadius.circular(12),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? const Color(0xFFEFF6FF)
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Row(
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                          child: imagePath != null
                                              ? Image.asset(
                                                  imagePath,
                                                  width: 45,
                                                  height: 45,
                                                  fit: BoxFit.cover,
                                                  errorBuilder:
                                                      (
                                                        context,
                                                        error,
                                                        stackTrace,
                                                      ) {
                                                        return _buildFallbackIcon();
                                                      },
                                                )
                                              : _buildFallbackIcon(),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                item.nama,
                                                style: const TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.bold,
                                                  color: Color(0xFF1E293B),
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                item.deskripsi ??
                                                    item.kategori ??
                                                    'Pasar Gamalama, Ternate',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: Colors.grey.shade600,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          Icons.chevron_right,
                                          color: Colors.grey.shade400,
                                          size: 20,
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),

          // 4. TOMBOL FLOATING BERGANTI LAYER DI KANAN ATAS
          if (!_showSearchResults)
            Positioned(
              top: MediaQuery.of(context).padding.top + 76,
              right: 16,
              child: FloatingActionButton.small(
                heroTag: 'layer_switch',
                backgroundColor: Colors.white,
                elevation: 4,
                onPressed: () {
                  setState(() {
                    _currentLayerIndex = (_currentLayerIndex + 1) % 3;
                  });
                },
                child: Icon(
                  _currentLayerIndex == 0
                      ? Icons.satellite_alt
                      : (_currentLayerIndex == 1
                            ? Icons.map_outlined
                            : Icons.dark_mode),
                  color: Colors.teal.shade800,
                  size: 22,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
