import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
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

  // Status Izin, Lokasi, & Rute Petunjuk Arah
  bool _isLocationGranted = false;
  LatLng? _currentUserLocation;
  double _currentHeading = 0.0;
  double _remainingDistance = 0.0;
  String _estimatedDuration = '-';
  String _directionInstruction = 'Menghitung petunjuk arah...';
  List<LatLng> _routePoints = [];
  StreamSubscription<Position>? _positionStreamSubscription;

  bool _isLoadingData = false;
  bool _isNavigating = false;
  bool _showSearchResults = false;

  @override
  void initState() {
    super.initState();
    _checkAndRequestPermission();
  }

  @override
  void dispose() {
    _positionStreamSubscription?.cancel();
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

    // JIKA DITOLAK -> Kunci total fitur lokasi & pencarian
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      _lockAllLocationFeatures();
      return;
    }

    // JIKA DIIZINKAN -> Aktifkan seluruh fitur lokasi
    if (permission == LocationPermission.whileInUse ||
        permission == LocationPermission.always) {
      if (mounted) {
        setState(() {
          _isLocationGranted = true;
          _selectedPedagang = widget.pedagang;
          _searchController.text = widget.pedagang.nama;
          _showSearchResults = false;
        });
      }

      try {
        Position pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
        );
        if (mounted && _isLocationGranted) {
          setState(() {
            _currentUserLocation = LatLng(pos.latitude, pos.longitude);
            _currentHeading = pos.heading;
          });
          if (_selectedPedagang != null) {
            await _fetchRouteAndDirections();
          }
        }
      } catch (_) {}

      await _loadData();
    }
  }

  void _lockAllLocationFeatures() {
    if (!mounted) return;
    setState(() {
      _isLocationGranted = false;
      _currentUserLocation = null;
      _selectedPedagang = null;
      _allPedagang = [];
      _filteredPedagang = [];
      _routePoints = [];
      _showSearchResults = false;
      _isLoadingData = false;
    });
  }

  // 2. MENGAMBIL GARIS RUTE & PETUNJUK ARAH (OSRM ROUTING API)
  Future<void> _fetchRouteAndDirections() async {
    if (!_isLocationGranted ||
        _currentUserLocation == null ||
        _selectedPedagang == null) {
      return;
    }

    final start = _currentUserLocation!;
    final end = LatLng(
      _selectedPedagang!.latitude,
      _selectedPedagang!.longitude,
    );

    // Hitung jarak awal & arah kompas
    double directDist = Geolocator.distanceBetween(
      start.latitude,
      start.longitude,
      end.latitude,
      end.longitude,
    );
    String cardinal = _getCardinalDirection(start, end);

    setState(() {
      _remainingDistance = directDist;
      _directionInstruction = 'Arahkan perjalanan ke $cardinal';
      _routePoints = [start, end]; // Garis sementara sambil memuat rute jalan
    });

    try {
      final url = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/'
        '${start.longitude},${start.latitude};${end.longitude},${end.latitude}'
        '?overview=full&geometries=geojson&steps=true',
      );

      final response = await http.get(url);
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['routes'] != null && data['routes'].isNotEmpty) {
          final route = data['routes'][0];
          final List coords = route['geometry']['coordinates'];
          final double distanceMeters = (route['distance'] as num).toDouble();
          final double durationSeconds = (route['duration'] as num).toDouble();

          // Ambil instruksi langkah pertama
          String stepInstruction =
              'Ikuti jalur menuju ${_selectedPedagang!.nama}';
          if (route['legs'] != null &&
              route['legs'].isNotEmpty &&
              route['legs'][0]['steps'] != null &&
              route['legs'][0]['steps'].isNotEmpty) {
            final step = route['legs'][0]['steps'][0];
            final String roadName = step['name'] ?? '';
            if (roadName.isNotEmpty) {
              stepInstruction = 'Menuju $roadName ($cardinal)';
            } else {
              stepInstruction = 'Lurus ke arah $cardinal menuju lokasi';
            }
          }

          if (mounted) {
            setState(() {
              _routePoints = coords
                  .map((c) => LatLng(c[1].toDouble(), c[0].toDouble()))
                  .toList();
              _remainingDistance = distanceMeters;
              _estimatedDuration = _formatDuration(durationSeconds);
              _directionInstruction = stepInstruction;
            });
          }
        }
      }
    } catch (_) {
      // Fallback tetap menggunakan garis lurus dan arah kompas jika offline
      if (mounted) {
        setState(() {
          _estimatedDuration = '${(directDist / 60).ceil()} mnt';
        });
      }
    }
  }

  String _getCardinalDirection(LatLng start, LatLng end) {
    double bearing = Geolocator.bearingBetween(
      start.latitude,
      start.longitude,
      end.latitude,
      end.longitude,
    );
    if (bearing < 0) bearing += 360;

    if (bearing >= 337.5 || bearing < 22.5) return 'Utara';
    if (bearing >= 22.5 && bearing < 67.5) return 'Timur Laut';
    if (bearing >= 67.5 && bearing < 112.5) return 'Timur';
    if (bearing >= 112.5 && bearing < 157.5) return 'Tenggara';
    if (bearing >= 157.5 && bearing < 202.5) return 'Selatan';
    if (bearing >= 202.5 && bearing < 247.5) return 'Barat Daya';
    if (bearing >= 247.5 && bearing < 292.5) return 'Barat';
    return 'Barat Laut';
  }

  String _formatDuration(double seconds) {
    int minutes = (seconds / 60).ceil();
    if (minutes >= 60) {
      int hours = minutes ~/ 60;
      int remMinutes = minutes % 60;
      return '$hours jam $remMinutes mnt';
    }
    return '$minutes mnt';
  }

  // 3. MULAI NAVIGASI REAL-TIME
  void _startLiveNavigation() async {
    if (!_isLocationGranted || _selectedPedagang == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Izin lokasi diperlukan untuk memulai navigasi.'),
          backgroundColor: Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() {
      _isNavigating = true;
      _showSearchResults = false;
    });

    await _fetchRouteAndDirections();

    const LocationSettings locationSettings = LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 3,
    );

    _positionStreamSubscription?.cancel();
    _positionStreamSubscription =
        Geolocator.getPositionStream(
          locationSettings: locationSettings,
        ).listen((Position position) {
          final newLatLng = LatLng(position.latitude, position.longitude);

          if (_selectedPedagang != null) {
            double distance = Geolocator.distanceBetween(
              position.latitude,
              position.longitude,
              _selectedPedagang!.latitude,
              _selectedPedagang!.longitude,
            );

            if (mounted) {
              setState(() {
                _currentUserLocation = newLatLng;
                _currentHeading = position.heading;
                _remainingDistance = distance;
                _directionInstruction =
                    'Arah ${_getCardinalDirection(newLatLng, LatLng(_selectedPedagang!.latitude, _selectedPedagang!.longitude))} menuju lokasi';
              });

              _mapController.move(newLatLng, 17.5);

              if (distance <= 12.0) {
                _onArrivedAtDestination();
              }
            }
          }
        });

    if (_currentUserLocation != null) {
      _mapController.move(_currentUserLocation!, 17.5);
    }
  }

  void _onArrivedAtDestination() {
    _stopLiveNavigation();
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.check_circle_rounded, color: Colors.green, size: 28),
            SizedBox(width: 10),
            Text('Sampai di Tujuan!'),
          ],
        ),
        content: Text(
          'Anda telah tiba di lokasi ${_selectedPedagang?.nama ?? "pedagang"}.',
          style: const TextStyle(fontSize: 14),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal.shade700,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => Navigator.pop(context),
            child: const Text('Selesai', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _stopLiveNavigation() {
    _positionStreamSubscription?.cancel();
    setState(() {
      _isNavigating = false;
    });
  }

  // 4. PROFIL LENGKAP PEDAGANG (MODAL BOTTOM SHEET)
  void _showMerchantProfileModal(PedagangModel pedagang) {
    final String? imagePath = _getImageAssetPath(pedagang.nama);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          padding: const EdgeInsets.all(20),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              // Header Profil Pedagang
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: imagePath != null
                        ? Image.asset(
                            imagePath,
                            width: 72,
                            height: 72,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) {
                              return _buildFallbackIcon(size: 72);
                            },
                          )
                        : _buildFallbackIcon(size: 72),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pedagang.nama,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF1E293B),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.teal.shade50,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                pedagang.kategori ?? 'Pedagang Pasar',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.teal.shade800,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Buka',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.green.shade800,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(
                              Icons.location_on_outlined,
                              size: 14,
                              color: Colors.grey.shade600,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                'Pasar Gamalama, Ternate',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey.shade600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(color: Color(0xFFF1F5F9)),
              const SizedBox(height: 8),
              // Detail Informasi Toko
              const Text(
                'Informasi & Dagangan',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                pedagang.deskripsi ??
                    'Menyediakan berbagai kebutuhan berkualitas dengan harga terjangkau di kawasan Pasar Gamalama, Kota Ternate.',
                style: const TextStyle(
                  fontSize: 14,
                  color: Color(0xFF334155),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.access_time,
                    size: 16,
                    color: Colors.teal.shade700,
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    'Jam Operasional: 07.00 - 21.00 WIT',
                    style: TextStyle(fontSize: 13, color: Color(0xFF475569)),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // Tombol Petunjuk Arah & Mulai Navigasi
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        side: BorderSide(color: Colors.teal.shade700),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () async {
                        Navigator.pop(context);
                        _selectPedagang(pedagang, openProfile: false);
                        await _fetchRouteAndDirections();
                      },
                      icon: Icon(Icons.alt_route, color: Colors.teal.shade700),
                      label: Text(
                        'Lihat Rute',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: Colors.teal.shade700,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal.shade700,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () {
                        Navigator.pop(context);
                        _selectPedagang(pedagang, openProfile: false);
                        _startLiveNavigation();
                      },
                      icon: const Icon(Icons.navigation, color: Colors.white),
                      label: const Text(
                        'Mulai Navigasi',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    );
  }

  String? _getImageAssetPath(String namePedagang) {
    final name = namePedagang.toLowerCase();
    if (name.contains('rempah')) return 'assets/pedagang rempah barito.jpeg';
    if (name.contains('baju')) return 'assets/pedagang baju barito.jpeg';
    if (name.contains('electronic') || name.contains('giga')) {
      return 'assets/gigacom.jpeg';
    }
    if (name.contains('pakaian')) return 'assets/pedagangpakaian.jpeg';
    if (name.contains('pertokoan') && name.contains('garuda')) {
      return 'assets/garudaelok.jpeg';
    }
    if (name.contains('ruko sinar jaya')) return 'assets/rukosinarjaya.jpeg';
    if (name.contains('depo mart')) return 'assets/depomart.jpeg';
    if (name.contains('pertokoan') && name.contains('makmur')) {
      return 'assets/makmur.jpeg';
    }
    if (name.contains('buah')) return 'assets/pedagangbuah.jpeg';
    if (name.contains('sembako')) return 'assets/pedagangsembako.jpeg';
    if (name.contains('ikan')) return 'assets/pedagangikan.jpeg';
    return null;
  }

  Future<void> _loadData() async {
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
    if (!_isLocationGranted) {
      setState(() {
        _filteredPedagang = [];
        _showSearchResults = true;
      });
      return;
    }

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

  void _selectPedagang(PedagangModel pedagang, {bool openProfile = true}) {
    if (!_isLocationGranted) return;

    setState(() {
      _selectedPedagang = pedagang;
      _searchController.text = pedagang.nama;
      _showSearchResults = false;
    });

    _mapController.move(LatLng(pedagang.latitude, pedagang.longitude), 17.5);
    _fetchRouteAndDirections();

    if (openProfile) {
      _showMerchantProfileModal(pedagang);
    }
  }

  String _formatDistance(double meters) {
    if (meters >= 1000) {
      return '${(meters / 1000).toStringAsFixed(1)} km';
    }
    return '${meters.round()} m';
  }

  Widget _buildFallbackIcon({double size = 45}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.teal.shade50,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        Icons.storefront_rounded,
        color: Colors.teal.shade700,
        size: size * 0.5,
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

              // GARIS RUTE PETUNJUK ARAH (POLYLINE)
              if (_isLocationGranted && _routePoints.isNotEmpty)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: _routePoints,
                      color: const Color(0xFF2563EB),
                      strokeWidth: 5.5,
                      borderColor: Colors.white,
                      borderStrokeWidth: 2.0,
                    ),
                  ],
                ),

              // MARKER PEDAGANG & LOKASI PENGGUNA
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
                          onTap: () =>
                              _selectPedagang(pedagang, openProfile: true),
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
                    // Marker Pengguna Real-time
                    if (_currentUserLocation != null)
                      Marker(
                        point: _currentUserLocation!,
                        width: 50,
                        height: 50,
                        child: Transform.rotate(
                          angle: (_currentHeading * (math.pi / 180)),
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.blue.withOpacity(0.2),
                            ),
                            child: Center(
                              child: Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.blueAccent.shade700,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 3,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.navigation,
                                  color: Colors.white,
                                  size: 14,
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
          if (!_isNavigating)
            Positioned(
              top: MediaQuery.of(context).padding.top + 12,
              left: 16,
              right: 16,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(
                    color: const Color(0xFF3B82F6),
                    width: 1.5,
                  ),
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
          if (!_isNavigating && _showSearchResults)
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
                                  onTap: () =>
                                      _selectPedagang(item, openProfile: true),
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

          // 4. TOMBOL FLOATING GANTI LAYER DI KANAN ATAS
          if (!_isNavigating && !_showSearchResults)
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

          // 5. KARTU RINGKASAN PROFIL & TOMBOL NAVIGASI DI BAWAH (SAAT TIDAK NAVIGASI)
          if (!_isNavigating && _isLocationGranted && _selectedPedagang != null)
            Positioned(
              bottom: 20,
              left: 16,
              right: 16,
              child: Container(
                padding: const EdgeInsets.all(14),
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
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () =>
                            _showMerchantProfileModal(_selectedPedagang!),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _selectedPedagang!.nama,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                                color: Color(0xFF1E293B),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Jarak: ${_formatDistance(_remainingDistance)} • $_estimatedDuration',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.teal.shade700,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Ketuk untuk lihat profil pedagang',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal.shade700,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: _startLiveNavigation,
                      icon: const Icon(
                        Icons.navigation,
                        color: Colors.white,
                        size: 18,
                      ),
                      label: const Text(
                        'Rute',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // 6. FLOATING CARD PETUNJUK ARAH & NAVIGASI AKTIF
          if (_isNavigating)
            Positioned(
              top: MediaQuery.of(context).padding.top + 16,
              left: 16,
              right: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: Colors.teal.shade800,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [
                    BoxShadow(color: Colors.black26, blurRadius: 10),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.turn_slight_right_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _directionInstruction,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Tujuan: ${_selectedPedagang?.nama ?? "-"}',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.white),
                          onPressed: _stopLiveNavigation,
                          tooltip: 'Hentikan Navigasi',
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black26,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Sisa Jarak: ${_formatDistance(_remainingDistance)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Estimasi: $_estimatedDuration',
                            style: const TextStyle(
                              color: Colors.amberAccent,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
