import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geocoding/geocoding.dart';
import 'package:firebase_auth/firebase_auth.dart';

// ─────────────────────────────────────────────
//  MODÈLE
// ─────────────────────────────────────────────

class _ActiveOffer {
  final String offerId;
  final String merchantId;
  final String merchantName;
  final String address;
  final String title;
  final String description;
  final double price;
  final int quantity;
  final DateTime? pickupDateTime;
  final LatLng position;

  const _ActiveOffer({
    required this.offerId,
    required this.merchantId,
    required this.merchantName,
    required this.address,
    required this.title,
    required this.description,
    required this.price,
    required this.quantity,
    required this.position,
    this.pickupDateTime,
  });
}

// ─────────────────────────────────────────────
//  PAGE CARTE
// ─────────────────────────────────────────────

class OsmMapPage extends StatefulWidget {
  final Position? userPosition;
  final double currentDistance;
  final bool isMerchant;
  final bool isEnglish;
  final bool isDarkMode;
  final List<String> favoriteMerchantIds;
  /// Si non null, la carte n'affiche que les offres de ce commerçant
  final String? filterMerchantId;

  const OsmMapPage({
    super.key,
    this.userPosition,
    this.currentDistance = 2000.0,
    this.isMerchant = false,
    this.isEnglish = false,
    this.isDarkMode = false,
    this.favoriteMerchantIds = const [],
    this.filterMerchantId,
  });

  @override
  State<OsmMapPage> createState() => _OsmMapPageState();
}

class _OsmMapPageState extends State<OsmMapPage> {
  final MapController _mapController = MapController();

  List<_ActiveOffer> _offers = [];
  bool _isLoading = true;
  _ActiveOffer? _selectedOffer;

  // Offres groupées par marchand (plusieurs offres = plusieurs fiches)
  int _offerPageIndex = 0;
  List<_ActiveOffer> _offersAtSelectedPoint = [];

  // Position de la boutique du commerçant (pour centrer la carte)
  LatLng? _merchantShopPosition;

  static const Color _koudGreen  = Color(0xFF84CC16);
  static const Color _koudPink   = Color(0xFFF9A8D4);
  static const Color _koudPurple = Color(0xFFB794F4);
  static const Color _koudOrange = Color(0xFFFFA040);
  static const Color _koudOrangeDark = Color(0xFFCC6800);

  // Couleurs adaptées au thème sombre
  Color get _cardBg => widget.isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;
  Color get _cardText => widget.isDarkMode ? Colors.white : const Color(0xFF1A1A1A);
  Color get _cardSubText => widget.isDarkMode ? Colors.white60 : Colors.grey.shade600;

  String t(String fr, String en) => widget.isEnglish ? en : fr;

  @override
  void initState() {
    super.initState();
    _loadOffers();
  }

  @override
  void didUpdateWidget(OsmMapPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Recentrage automatique quand la position GPS arrive
    // En mode profil public (filterMerchantId), on ne recentre pas sur l'utilisateur
    if (oldWidget.userPosition == null && widget.userPosition != null &&
        widget.filterMerchantId == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _mapController.move(
          LatLng(widget.userPosition!.latitude, widget.userPosition!.longitude),
          14.0,
        );
      });
    }
    // Rechargement si langue ou mode changent
    if (oldWidget.isEnglish != widget.isEnglish ||
        oldWidget.isMerchant != widget.isMerchant) {
      _loadOffers();
    }
  }

  // ── Chargement ────────────────────────────────────────────────────────────

  Future<void> _loadOffers() async {
    setState(() { _isLoading = true; _selectedOffer = null; _offersAtSelectedPoint = []; });

    if (widget.filterMerchantId != null) {
      await _loadSingleMerchantOffers(widget.filterMerchantId!);
    } else if (widget.isMerchant) {
      await _loadMerchantOwnOffers();
    } else {
      await _loadActiveOffersNearby();
    }
  }

  /// MODE CONSOMMATEUR — offres actives dans le rayon sélectionné
  Future<void> _loadActiveOffersNearby() async {
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('flash_offers')
          .where('isActive', isEqualTo: true)
          .get();

      final List<_ActiveOffer> offers = [];

      for (final doc in snapshot.docs) {
        final data = doc.data();
        final int qty = (data['quantity'] ?? 0) as int;
        if (qty <= 0) continue;

        final String merchantId = data['merchantId'] ?? '';
        if (merchantId.isEmpty) continue;

        String address = '';
        try {
          final mDoc = await FirebaseFirestore.instance.collection('users').doc(merchantId).get();
          address = (mDoc.data()?['address'] ?? '').toString().trim();
        } catch (_) {}
        if (address.isEmpty) continue;

        try {
          final locations = await locationFromAddress(address);
          if (locations.isEmpty) continue;

          final LatLng pos = LatLng(locations.first.latitude, locations.first.longitude);

          // Filtrer par distance si la position utilisateur est connue
          if (widget.userPosition != null) {
            final double dist = Geolocator.distanceBetween(
              widget.userPosition!.latitude, widget.userPosition!.longitude,
              pos.latitude, pos.longitude,
            );
            if (dist > widget.currentDistance) continue;
          }

          DateTime? pickup;
          if (data['pickupDateTime'] != null) {
            pickup = (data['pickupDateTime'] as Timestamp).toDate();
          }

          offers.add(_ActiveOffer(
            offerId:      doc.id,
            merchantId:   merchantId,
            merchantName: data['merchantName'] ?? 'Commerçant',
            address:      address,
            title:        data['title'] ?? '',
            description:  data['description'] ?? '',
            price:        (data['price'] ?? 0).toDouble(),
            quantity:     qty,
            position:     pos,
            pickupDateTime: pickup,
          ));
        } catch (_) {}
      }

      if (mounted) setState(() { _offers = offers; _isLoading = false; });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// MODE PROFIL PUBLIC — offres actives d'un commerçant spécifique
  Future<void> _loadSingleMerchantOffers(String merchantId) async {
    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('flash_offers')
          .where('merchantId', isEqualTo: merchantId)
          .where('isActive', isEqualTo: true)
          .get();

      String address = '';
      LatLng? pos;
      try {
        final mDoc = await FirebaseFirestore.instance.collection('users').doc(merchantId).get();
        address = (mDoc.data()?['address'] ?? '').toString().trim();
        if (address.isNotEmpty) {
          final locations = await locationFromAddress(address);
          if (locations.isNotEmpty) {
            pos = LatLng(locations.first.latitude, locations.first.longitude);
            _merchantShopPosition = pos;
            // Centrer immédiatement la carte sur le magasin
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _mapController.move(pos!, 15.0);
            });
          }
        }
      } catch (_) {}

      if (pos == null) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final List<_ActiveOffer> offers = [];
      final now = DateTime.now();

      for (final doc in snapshot.docs) {
        final data = doc.data();
        final int qty = (data['quantity'] ?? 0) as int;
        if (qty <= 0) continue;
        DateTime? pickup;
        if (data['pickupDateTime'] != null) {
          pickup = (data['pickupDateTime'] as Timestamp).toDate();
          if (pickup.isBefore(now)) continue; // exclure expirées
        }
        offers.add(_ActiveOffer(
          offerId:      doc.id,
          merchantId:   merchantId,
          merchantName: data['merchantName'] ?? '',
          address:      address,
          title:        data['title'] ?? '',
          description:  data['description'] ?? '',
          price:        (data['price'] ?? 0).toDouble(),
          quantity:     qty,
          position:     pos!,
          pickupDateTime: pickup,
        ));
      }

      if (mounted) setState(() { _offers = offers; _isLoading = false; });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// MODE COMMERÇANT — ses propres annonces actives
  Future<void> _loadMerchantOwnOffers() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) { if (mounted) setState(() => _isLoading = false); return; }

    try {
      final snapshot = await FirebaseFirestore.instance
          .collection('flash_offers')
          .where('merchantId', isEqualTo: user.uid)
          .where('isActive', isEqualTo: true)
          .get();

      // Récupérer l'adresse du commerçant (une seule fois)
      String address = '';
      try {
        final mDoc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
        address = (mDoc.data()?['address'] ?? '').toString().trim();
      } catch (_) {}

      LatLng? pos;
      if (address.isNotEmpty) {
        try {
          final locations = await locationFromAddress(address);
          if (locations.isNotEmpty) {
            pos = LatLng(locations.first.latitude, locations.first.longitude);
          }
        } catch (_) {}
      }

      final List<_ActiveOffer> offers = [];
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final int qty = (data['quantity'] ?? 0) as int;
        if (qty <= 0) continue;

        DateTime? pickup;
        if (data['pickupDateTime'] != null) {
          pickup = (data['pickupDateTime'] as Timestamp).toDate();
        }

        offers.add(_ActiveOffer(
          offerId:      doc.id,
          merchantId:   user.uid,
          merchantName: data['merchantName'] ?? '',
          address:      address,
          title:        data['title'] ?? '',
          description:  data['description'] ?? '',
          price:        (data['price'] ?? 0).toDouble(),
          quantity:     qty,
          position:     pos ?? const LatLng(48.8566, 2.3522),
          pickupDateTime: pickup,
        ));
      }

      if (mounted) setState(() { _offers = offers; _isLoading = false; });
      // Centrer la carte sur la boutique du commercant
      if (pos != null && mounted) {
        setState(() => _merchantShopPosition = pos);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _mapController.move(pos!, 15.0);
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ── Sélection d'un point (gère plusieurs offres au même endroit) ──────────

  void _onMarkerTap(LatLng position) {
    // Regrouper toutes les offres à cette position (même commerçant = même adresse)
    final group = _offers.where((o) =>
      (o.position.latitude - position.latitude).abs() < 0.0001 &&
      (o.position.longitude - position.longitude).abs() < 0.0001
    ).toList();

    setState(() {
      _offersAtSelectedPoint = group;
      _offerPageIndex = 0;
      _selectedOffer = group.isNotEmpty ? group[0] : null;
    });
  }

  // ── Réservation (mode consommateur) ───────────────────────────────────────

  Future<void> _executeReservation(_ActiveOffer offer, int qty) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      await FirebaseFirestore.instance.collection('reservations').add({
        'userId':       user.uid,
        'userName':     user.displayName ?? 'Client',
        'merchantId':   offer.merchantId,
        'offerId':      offer.offerId,
        'merchantName': offer.merchantName,
        'title':        offer.title,
        'price':        offer.price,
        'quantity':     qty,
        'totalPrice':   offer.price * qty,
        'reservedAt':   FieldValue.serverTimestamp(),
      });

      await FirebaseFirestore.instance
          .collection('flash_offers')
          .doc(offer.offerId)
          .update({'quantity': FieldValue.increment(-qty)});

      if (!mounted) return;

      setState(() {
        final idx = _offers.indexWhere((o) => o.offerId == offer.offerId);
        if (idx != -1) {
          final old = _offers[idx];
          final newQty = old.quantity - qty;
          if (newQty <= 0) {
            _offers.removeAt(idx);
            _offersAtSelectedPoint.removeWhere((o) => o.offerId == offer.offerId);
            if (_offersAtSelectedPoint.isEmpty) {
              _selectedOffer = null;
            } else {
              _offerPageIndex = 0;
              _selectedOffer = _offersAtSelectedPoint[0];
            }
          } else {
            final updated = _ActiveOffer(
              offerId: old.offerId, merchantId: old.merchantId,
              merchantName: old.merchantName, address: old.address,
              title: old.title, description: old.description,
              price: old.price, quantity: newQty,
              position: old.position, pickupDateTime: old.pickupDateTime,
            );
            _offers[idx] = updated;
            final gIdx = _offersAtSelectedPoint.indexWhere((o) => o.offerId == offer.offerId);
            if (gIdx != -1) _offersAtSelectedPoint[gIdx] = updated;
            _selectedOffer = updated;
          }
        }
      });

      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(children: [
            const Icon(Icons.check_circle, color: _koudGreen, size: 28),
            const SizedBox(width: 10),
            Text(t("Réservé !", "Booked!"), style: const TextStyle(fontWeight: FontWeight.bold)),
          ]),
          content: Text(
            t("Vous avez réservé $qty x ${offer.title}\n\nPrésentez-vous chez ${offer.merchantName} pour régler ${(offer.price * qty).toStringAsFixed(2)} €.",
              "You booked $qty x ${offer.title}\n\nGo to ${offer.merchantName} to pay ${(offer.price * qty).toStringAsFixed(2)} €."),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text("OK", style: const TextStyle(color: _koudPink, fontWeight: FontWeight.bold, fontSize: 16)),
            ),
          ],
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t("Erreur lors de la réservation.", "Booking error.")), backgroundColor: Colors.red),
      );
    }
  }

  void _showReservationDialog(_ActiveOffer offer) {
    int selectedQty = 1;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(offer.title, style: const TextStyle(fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text("${offer.price.toStringAsFixed(2)} € / ${t('unité', 'unit')}",
                  style: const TextStyle(color: _koudGreen, fontWeight: FontWeight.bold, fontSize: 18)),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(t("Quantité : ", "Quantity: "), style: const TextStyle(fontSize: 15)),
                  IconButton(
                    onPressed: selectedQty > 1 ? () => setDialogState(() => selectedQty--) : null,
                    icon: const Icon(Icons.remove_circle_outline), color: _koudPink,
                  ),
                  Text("$selectedQty", style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  IconButton(
                    onPressed: selectedQty < offer.quantity ? () => setDialogState(() => selectedQty++) : null,
                    icon: const Icon(Icons.add_circle_outline), color: _koudPink,
                  ),
                ],
              ),
              Text("${t('Total', 'Total')} : ${(offer.price * selectedQty).toStringAsFixed(2)} €",
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx),
                child: Text(t("ANNULER", "CANCEL"), style: const TextStyle(color: Colors.grey))),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: _koudPink,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
              onPressed: () { Navigator.pop(ctx); _executeReservation(offer, selectedQty); },
              child: Text(t("CONFIRMER", "CONFIRM"),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  LatLng get _centerPosition {
    // En mode commerçant, centrer sur la boutique si disponible
    if (widget.isMerchant && _merchantShopPosition != null) {
      return _merchantShopPosition!;
    }
    // En mode profil public, centrer sur le magasin du commerçant filtré
    if (widget.filterMerchantId != null && _merchantShopPosition != null) {
      return _merchantShopPosition!;
    }
    if (widget.userPosition != null) {
      return LatLng(widget.userPosition!.latitude, widget.userPosition!.longitude);
    }
    return const LatLng(48.8566, 2.3522);
  }

  String _formatDistance(double meters) => meters < 1000
      ? "${meters.toStringAsFixed(0)} m"
      : "${(meters / 1000).toStringAsFixed(1)} km";

  String _formatPickup(DateTime dt) {
    final months = widget.isEnglish
        ? ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec']
        : ['jan','fév','mar','avr','mai','juin','juil','août','sep','oct','nov','déc'];
    return "${dt.day} ${months[dt.month - 1]} · ${dt.hour.toString().padLeft(2,'0')}h${dt.minute.toString().padLeft(2,'0')}";
  }

  /// Convertit une distance en mètres en degrés (approximation pour le cercle)
  double _metersToLatDegrees(double meters) => meters / 111320.0;

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _centerPosition,
            initialZoom: 14.0,
            onTap: (_, __) => setState(() { _selectedOffer = null; _offersAtSelectedPoint = []; }),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.votre_nom.koudpousse',
            ),

            // ── Cercle de distance (consommateur uniquement) ──
            if (!widget.isMerchant && widget.userPosition != null)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: _centerPosition,
                    radius: widget.currentDistance,
                    useRadiusInMeter: true,
                    color: Colors.red.withOpacity(0.07),
                    borderColor: Colors.red.withOpacity(0.35),
                    borderStrokeWidth: 1.5,
                  ),
                ],
              ),

            MarkerLayer(
              markers: [
                // ── Point vert : utilisateur (consommateur seulement) ──
                if (!widget.isMerchant && widget.userPosition != null)
                  Marker(
                    point: _centerPosition,
                    width: 14,
                    height: 14,
                    child: Container(
                      decoration: BoxDecoration(
                        color: _koudGreen,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: [BoxShadow(color: _koudGreen.withOpacity(0.5), blurRadius: 6, spreadRadius: 1)],
                      ),
                    ),
                  ),

                // ── Points commerçants / propres offres ──
                ..._buildMarkers(),
              ],
            ),
          ],
        ),

        // ── Chargement ──
        if (_isLoading)
          Positioned(
            top: 16, left: 0, right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: _cardBg,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 8)],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: _koudGreen)),
                    const SizedBox(width: 10),
                    Text(t("Chargement des offres...", "Loading offers..."),
                        style: TextStyle(fontSize: 13, color: _cardText)),
                  ],
                ),
              ),
            ),
          ),

        // ── Message "aucune offre" ──
        if (!_isLoading && _offers.isEmpty)
          Positioned(
            top: 16, left: 24, right: 24,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.12), blurRadius: 8)],
              ),
              child: Text(
                widget.isMerchant
                    ? t("Vous n'avez aucune offre active pour le moment.", "You have no active offers at the moment.")
                    : t("Aucune offre dans ce rayon.", "No offers in this radius."),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: widget.isDarkMode ? Colors.white54 : Colors.grey),
              ),
            ),
          ),

        // ── Fiche offre (avec pagination si plusieurs offres au même point) ──
        if (_selectedOffer != null)
          Positioned(
            bottom: 24, left: 16, right: 16,
            child: widget.isMerchant
                ? _buildMerchantOfferCard(_selectedOffer!)
                : _buildCustomerOfferCard(_selectedOffer!),
          ),

        // ── Bouton recentrer ──
        Positioned(
          bottom: _selectedOffer != null ? 220 : 24,
          right: 16,
          child: FloatingActionButton(
            mini: true, heroTag: 'recenter',
            onPressed: () => _mapController.move(_centerPosition, 14.0),
            backgroundColor: _cardBg,
            child: Icon(Icons.my_location, color: widget.isDarkMode ? _koudGreen : Colors.blue),
          ),
        ),

        // ── Bouton actualiser ──
        Positioned(
          bottom: _selectedOffer != null ? 272 : 76,
          right: 16,
          child: FloatingActionButton(
            mini: true, heroTag: 'refresh',
            onPressed: _loadOffers,
            backgroundColor: _cardBg,
            child: const Icon(Icons.refresh, color: _koudGreen),
          ),
        ),
      ],
    );
  }

  // ── Marqueurs (dédupliqués par position) ──────────────────────────────────

  List<Marker> _buildMarkers() {
    // Regrouper par position pour n'afficher qu'un seul point par adresse
    final Map<String, List<_ActiveOffer>> groups = {};
    for (final o in _offers) {
      final key = "${o.position.latitude.toStringAsFixed(4)}_${o.position.longitude.toStringAsFixed(4)}";
      groups.putIfAbsent(key, () => []).add(o);
    }

    return groups.values.map((group) {
      final pos = group.first.position;
      final bool selected = _offersAtSelectedPoint.isNotEmpty &&
          ((_offersAtSelectedPoint.first.position.latitude - pos.latitude).abs() < 0.0001);
      final bool hasManyOffers = group.length > 1;

      return Marker(
        point: pos,
        width: hasManyOffers ? 26 : 16,
        height: hasManyOffers ? 26 : 16,
        child: GestureDetector(
          onTap: () => _onMarkerTap(pos),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: hasManyOffers ? 22 : 14,
                height: hasManyOffers ? 22 : 14,
                decoration: BoxDecoration(
                  color: widget.isMerchant
                      ? (selected ? _koudOrangeDark : _koudOrange)
                      : (selected ? _koudPurple : _koudPink),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: [BoxShadow(
                    color: (selected ? (widget.isMerchant ? _koudOrangeDark : _koudPurple) : (widget.isMerchant ? _koudOrange : _koudPink)).withOpacity(0.5),
                    blurRadius: 6, spreadRadius: 1,
                  )],
                ),
              ),
              // Badge nombre d'offres
              if (hasManyOffers)
                Text("${group.length}", style: const TextStyle(
                  color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      );
    }).toList();
  }

  // ── Fiche consommateur ────────────────────────────────────────────────────

  Widget _buildCustomerOfferCard(_ActiveOffer offer) {
    final bool isGuest = FirebaseAuth.instance.currentUser == null;
    final bool hasMultiple = _offersAtSelectedPoint.length > 1;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(widget.isDarkMode ? 0.4 : 0.15), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // En-tête : nom commerçant + cœur favori + pagination + fermer
          Row(
            children: [
              Container(width: 8, height: 8,
                  decoration: const BoxDecoration(color: _koudPink, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(offer.merchantName,
                          style: const TextStyle(color: _koudPink, fontWeight: FontWeight.bold, fontSize: 13),
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    if (widget.favoriteMerchantIds.contains(offer.merchantId)) ...[
                      const SizedBox(width: 5),
                      const Icon(Icons.favorite, size: 13, color: _koudPink),
                    ],
                  ],
                ),
              ),
              if (hasMultiple) ...[
                IconButton(
                  padding: EdgeInsets.zero, constraints: const BoxConstraints(),
                  icon: Icon(Icons.chevron_left, size: 20, color: _cardText),
                  onPressed: _offerPageIndex > 0 ? () => setState(() {
                    _offerPageIndex--;
                    _selectedOffer = _offersAtSelectedPoint[_offerPageIndex];
                  }) : null,
                ),
                Text("${_offerPageIndex + 1}/${_offersAtSelectedPoint.length}",
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: _cardText)),
                IconButton(
                  padding: EdgeInsets.zero, constraints: const BoxConstraints(),
                  icon: Icon(Icons.chevron_right, size: 20, color: _cardText),
                  onPressed: _offerPageIndex < _offersAtSelectedPoint.length - 1
                      ? () => setState(() {
                            _offerPageIndex++;
                            _selectedOffer = _offersAtSelectedPoint[_offerPageIndex];
                          })
                      : null,
                ),
              ],
              GestureDetector(
                onTap: () => setState(() { _selectedOffer = null; _offersAtSelectedPoint = []; }),
                child: const Icon(Icons.close, color: Colors.grey, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 8),

          Text(offer.title,
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: _cardText)),
          const SizedBox(height: 4),

          if (offer.description.isNotEmpty)
            Text(offer.description, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _cardSubText, fontSize: 13, height: 1.4)),

          if (offer.pickupDateTime != null) ...[
            const SizedBox(height: 6),
            Row(children: [
              const Icon(Icons.access_time, size: 13, color: _koudPink),
              const SizedBox(width: 4),
              Text(_formatPickup(offer.pickupDateTime!),
                  style: const TextStyle(color: _koudPink, fontSize: 12, fontWeight: FontWeight.w600)),
            ]),
          ],

          const SizedBox(height: 8),

          Row(children: [
            const Icon(Icons.location_on_outlined, size: 13, color: Colors.grey),
            const SizedBox(width: 4),
            Expanded(child: Text(offer.address, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.grey, fontSize: 12))),
            if (widget.userPosition != null) ...[
              const SizedBox(width: 8),
              const Icon(Icons.directions_walk, size: 13, color: _koudGreen),
              const SizedBox(width: 2),
              Text(
                _formatDistance(Geolocator.distanceBetween(
                  widget.userPosition!.latitude, widget.userPosition!.longitude,
                  offer.position.latitude, offer.position.longitude,
                )),
                style: const TextStyle(color: _koudGreen, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ]),

          const SizedBox(height: 14),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text("${offer.price.toStringAsFixed(2)} €",
                    style: const TextStyle(color: _koudGreen, fontWeight: FontWeight.bold, fontSize: 22)),
                Text("${offer.quantity} ${t('restant', 'left')}${offer.quantity > 1 && !widget.isEnglish ? 's' : ''}",
                    style: const TextStyle(color: Colors.grey, fontSize: 12)),
              ]),
              ElevatedButton(
                onPressed: isGuest ? null : () => _showReservationDialog(offer),
                style: ElevatedButton.styleFrom(
                  backgroundColor: isGuest ? Colors.grey : _koudPink,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                ),
                child: Text(
                  isGuest ? t("Connexion requise", "Login required") : t("RÉSERVER", "BOOK"),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Fiche commerçant (ses propres offres) ─────────────────────────────────

  Widget _buildMerchantOfferCard(_ActiveOffer offer) {
    final bool hasMultiple = _offersAtSelectedPoint.length > 1;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(widget.isDarkMode ? 0.4 : 0.15), blurRadius: 18, offset: const Offset(0, 6))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(width: 8, height: 8,
                decoration: const BoxDecoration(color: _koudOrange, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Text(t("Mon annonce active", "My active offer"),
                style: const TextStyle(color: _koudOrange, fontWeight: FontWeight.bold, fontSize: 13)),
            const Spacer(),
            if (hasMultiple) ...[
              IconButton(
                padding: EdgeInsets.zero, constraints: const BoxConstraints(),
                icon: Icon(Icons.chevron_left, size: 20, color: _cardText),
                onPressed: _offerPageIndex > 0 ? () => setState(() {
                  _offerPageIndex--;
                  _selectedOffer = _offersAtSelectedPoint[_offerPageIndex];
                }) : null,
              ),
              Text("${_offerPageIndex + 1}/${_offersAtSelectedPoint.length}",
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: _cardText)),
              IconButton(
                padding: EdgeInsets.zero, constraints: const BoxConstraints(),
                icon: Icon(Icons.chevron_right, size: 20, color: _cardText),
                onPressed: _offerPageIndex < _offersAtSelectedPoint.length - 1
                    ? () => setState(() {
                          _offerPageIndex++;
                          _selectedOffer = _offersAtSelectedPoint[_offerPageIndex];
                        })
                    : null,
              ),
            ],
            GestureDetector(
              onTap: () => setState(() { _selectedOffer = null; _offersAtSelectedPoint = []; }),
              child: const Icon(Icons.close, color: Colors.grey, size: 18),
            ),
          ]),
          const SizedBox(height: 10),

          Text(offer.title,
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: _cardText)),
          const SizedBox(height: 4),

          if (offer.description.isNotEmpty)
            Text(offer.description, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _cardSubText, fontSize: 13, height: 1.4)),

          const SizedBox(height: 10),

          // Infos synthétiques
          Row(children: [
            _infoChip(Icons.euro, "${offer.price.toStringAsFixed(2)} €", _koudGreen),
            const SizedBox(width: 8),
            _infoChip(Icons.inventory_2_outlined,
                "${offer.quantity} ${t('restant', 'left')}${offer.quantity > 1 && !widget.isEnglish ? 's' : ''}", Colors.blueGrey),
          ]),

          if (offer.pickupDateTime != null) ...[
            const SizedBox(height: 8),
            _infoChip(Icons.access_time, _formatPickup(offer.pickupDateTime!), _koudPink),
          ],

          const SizedBox(height: 14),

          // Vue "comme les clients me voient"
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _koudOrange.withOpacity(0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(children: [
              const Icon(Icons.visibility_outlined, size: 15, color: _koudOrange),
              const SizedBox(width: 8),
              Expanded(child: Text(
                t("Visible par les clients dans un rayon défini par leurs préférences.",
                  "Visible to customers within their selected radius."),
                style: const TextStyle(fontSize: 12, color: _koudOrange),
              )),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _infoChip(IconData icon, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}