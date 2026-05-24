import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:math' as math;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'firebase_options.dart';
import 'radarpage.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  runApp(const KoudpousseApp());
}

class KoudpousseApp extends StatefulWidget {
  const KoudpousseApp({super.key});

  @override
  State<KoudpousseApp> createState() => _KoudpousseAppState();
}

class _KoudpousseAppState extends State<KoudpousseApp> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey = GlobalKey<ScaffoldMessengerState>();
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  bool _isRegistering = false;
  bool _isDarkMode = false;
  bool _isLoggedIn = false;
  bool _isGuest = false;
  bool _isMerchantAccount = false; 
  bool _isEnglish = false;
  int _currentIndex = 0;
  String? _loginErrorMessage; 
  bool _isLoading = false;

  final double _defaultDistance = 2000.0;
  final bool _defaultNotifications = true;
  final bool _defaultDarkMode = false;
  double _currentDistance = 2000.0;
  bool _notificationsEnabled = true;
  
  String? _userAddress;

  // Position GPS du client
  Position? _userPosition;

  // Champs profil commerçant supplémentaires
  String? _merchantDescription;
  String? _merchantPhone;
  String? _merchantWebsite;

  // Favoris commerçants (liste d'IDs)
  List<String> _favoriteMerchantIds = [];



  final _formKey = GlobalKey<FormState>();
  final TextEditingController _idController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController = TextEditingController();

  final _offerFormKey = GlobalKey<FormState>();
  final TextEditingController _offerTitleController = TextEditingController();
  final TextEditingController _offerDescController = TextEditingController();
  final TextEditingController _offerPriceController = TextEditingController();
  final TextEditingController _offerQuantityController = TextEditingController();

  DateTime _offerPickupDate = DateTime.now();
  TimeOfDay _offerPickupTime = TimeOfDay.now();
  String? _selectedOfferCategory;

  // Catégories disponibles
  static const List<Map<String, dynamic>> _categories = [
    {'key': 'food', 'fr': '🍔 Alimentation', 'en': '🍔 Food'},
    {'key': 'bakery', 'fr': '🥐 Boulangerie / Pâtisserie', 'en': '🥐 Bakery / Pastry'},
    {'key': 'fruits', 'fr': '🥦 Fruits & Légumes', 'en': '🥦 Fruits & Vegetables'},
    {'key': 'drinks', 'fr': '🍹 Boissons', 'en': '🍹 Drinks'},
    {'key': 'beauty', 'fr': '💄 Beauté & Bien-être', 'en': '💄 Beauty & Wellness'},
    {'key': 'fashion', 'fr': '👗 Mode & Vêtements', 'en': '👗 Fashion & Clothes'},
    {'key': 'flowers', 'fr': '🌸 Fleurs & Plantes', 'en': '🌸 Flowers & Plants'},
    {'key': 'services', 'fr': '🔧 Services', 'en': '🔧 Services'},
    {'key': 'other', 'fr': '📦 Autre', 'en': '📦 Other'},
  ];
  Set<String> _flashFilterCategories = {}; // filtres actifs dans l'onglet Flash
  String _flashSearchQuery = '';
  bool _flashShowBeyondRadius = false; // afficher les offres hors rayon
  String _flashSortMode = 'none'; // 'none', 'favorites', 'price_asc', 'price_desc', 'distance'
  final Map<String, double?> _flashDistanceCache = {}; // cache merchantId -> distance en metres
  final TextEditingController _searchController = TextEditingController();

  final Color _koudPink = const Color(0xFFF9A8D4);
  final Color _koudGreen = const Color(0xFF84CC16); 
  
  final Color _koudBlack = const Color(0xFF121212);
  final Color _koudDarkCard = const Color(0xFF1E1E1E);
  final Color _koudBg = const Color(0xFFFDF2F8);

  Color get _cardColor => _isDarkMode ? _koudDarkCard : Colors.white;
  Color get _textColor => _isDarkMode ? Colors.white : const Color(0xFF1A1A1A);

  String t(String fr, String en) => _isEnglish ? en : fr;

  String _getAuthErrorMessage(String code) {
    if (_isEnglish) return code; 
    switch (code) {
      case 'user-not-found': return "Aucun utilisateur trouvé avec cet email.";
      case 'wrong-password': return "Mot de passe incorrect.";
      case 'invalid-credential': return "L'email ou le mot de passe est incorrect.";
      case 'email-already-in-use': return "Cet email est déjà utilisé par un autre compte.";
      case 'invalid-email': return "L'adresse email n'est pas valide.";
      case 'weak-password': return "Le mot de passe est trop faible (minimum 6 caractères).";
      case 'network-request-failed': return "Problème de connexion internet.";
      case 'channel-error': return "Veuillez remplir tous les champs.";
      default: return "Une erreur est survenue ($code).";
    }
  }

  @override
  void initState() {
    super.initState();
    _checkExistingSession();
    _getUserLocation(); // Récupérer la position dès le démarrage
  }

  // ─────────────────────────────────────────────
  //  GESTION DE LA GÉOLOCALISATION
  // ─────────────────────────────────────────────

  /// Demande la permission et récupère la position GPS du client.
  Future<void> _getUserLocation() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return;

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) return;
      }
      if (permission == LocationPermission.deniedForever) return;

      Position position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
      );
      setState(() => _userPosition = position);
    } catch (_) {
      // La géolocalisation est optionnelle – on ne bloque pas l'app
    }
  }

  /// Convertit une adresse textuelle en coordonnées puis calcule la distance
  /// avec la position du client. Retourne null si impossible.
  Future<double?> _getDistanceToAddress(String address) async {
    if (_userPosition == null || address.trim().isEmpty) return null;
    try {
      List<Location> locations = await locationFromAddress(address);
      if (locations.isEmpty) return null;
      double distanceInMeters = Geolocator.distanceBetween(
        _userPosition!.latitude,
        _userPosition!.longitude,
        locations.first.latitude,
        locations.first.longitude,
      );
      return distanceInMeters;
    } catch (_) {
      return null;
    }
  }

  /// Met a jour le cache de distances pour l'onglet Flash et declenche un rebuild.
  Future<void> _getDistanceToMerchant(String merchantId) async {
    if (_userPosition == null) return;
    try {
      final doc = await FirebaseFirestore.instance.collection('users').doc(merchantId).get();
      if (!doc.exists) { setState(() => _flashDistanceCache[merchantId] = double.maxFinite); return; }
      final address = (doc.data() as Map<String, dynamic>)['address']?.toString().trim() ?? '';
      if (address.isEmpty) { setState(() => _flashDistanceCache[merchantId] = double.maxFinite); return; }
      final dist = await _getDistanceToAddress(address);
      if (mounted) setState(() => _flashDistanceCache[merchantId] = dist ?? double.maxFinite);
    } catch (_) {
      if (mounted) setState(() => _flashDistanceCache[merchantId] = double.maxFinite);
    }
  }

  /// Formate la distance en m ou km.
  String _formatDistance(double meters) {
    if (meters < 1000) {
      return "${meters.toStringAsFixed(0)} m";
    } else {
      return "${(meters / 1000).toStringAsFixed(1)} km";
    }
  }

  /// Formate un prix : retire le .0 si le prix est rond (ex: 5.0 → "5", 5.50 → "5.5").
  String _formatPrice(dynamic price) {
    final double p = (price as num).toDouble();
    if (p == p.truncateToDouble()) return p.toInt().toString();
    return p.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '');
  }

  // ─────────────────────────────────────────────

  void _checkExistingSession() {
    FirebaseAuth.instance.authStateChanges().listen((User? user) {
      if (user != null) {
        if (!_isLoggedIn) {
          setState(() {
            _isLoggedIn = true;
            _isGuest = false;
          });
          _loadUserSettings(); 
        }
      } else {
        if (!_isGuest && _isLoggedIn) {
          setState(() {
            _isLoggedIn = false;
          });
        }
      }
    });
  }

  Future<void> _selectDate() async {
    final BuildContext? context = _navigatorKey.currentContext;
    if (context == null) return;
    
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _offerPickupDate,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: _koudPink, 
              onPrimary: Colors.white, 
              surface: _cardColor,
              onSurface: _textColor,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && picked != _offerPickupDate) {
      setState(() {
        _offerPickupDate = picked;
      });
    }
  }

  Future<void> _selectTime() async {
    final BuildContext? context = _navigatorKey.currentContext;
    if (context == null) return;

    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: _offerPickupTime,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: _koudPink, 
              onPrimary: Colors.white, 
              surface: _cardColor,
              onSurface: _textColor,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && picked != _offerPickupTime) {
      setState(() {
        _offerPickupTime = picked;
      });
    }
  }

  void _showOfferDetails(String offerId, Map<String, dynamic> offerData, bool isAvailable, String pickupText) {
    showModalBottomSheet(
      context: _navigatorKey.currentContext!,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        decoration: BoxDecoration(
          color: _cardColor, 
          borderRadius: const BorderRadius.vertical(top: Radius.circular(25))
        ),
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom, left: 25, right: 25, top: 15),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.grey.shade400, borderRadius: BorderRadius.circular(10)))),
              const SizedBox(height: 25),
              
              Text(offerData['title'] ?? '', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: _textColor)),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    t("Proposé par ", "Offered by "),
                    style: TextStyle(color: _textColor.withOpacity(0.5), fontSize: 13),
                  ),
                  GestureDetector(
                    onTap: () {
                      Navigator.pop(context);
                      _openMerchantPublicProfile(offerData['merchantId'] as String);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: _koudPink.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: _koudPink.withOpacity(0.3), width: 1),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.storefront, size: 13, color: _koudPink),
                          const SizedBox(width: 5),
                          Text(
                            offerData['merchantName'] ?? '',
                            style: TextStyle(color: _koudPink, fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              
              // ── Adresse + distance ──
              FutureBuilder<DocumentSnapshot>(
                future: FirebaseFirestore.instance.collection('users').doc(offerData['merchantId']).get(),
                builder: (context, snapshot) {
                  String address = t("Recherche de l'adresse...", "Loading address...");
                  if (snapshot.connectionState == ConnectionState.done) {
                    if (snapshot.hasData && snapshot.data!.exists) {
                      final merchantData = snapshot.data!.data() as Map<String, dynamic>;
                      address = (merchantData['address'] != null && merchantData['address'].toString().trim().isNotEmpty) 
                          ? merchantData['address'] 
                          : t("Adresse non renseignée par le commerçant", "Address not provided by merchant");
                    } else {
                      address = t("Adresse introuvable", "Address not found");
                    }
                  }

                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _koudGreen.withOpacity(0.07),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _koudGreen.withOpacity(0.15)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.location_on_rounded, color: _koudGreen, size: 18),
                            const SizedBox(width: 8),
                            Expanded(child: Text(address, style: TextStyle(color: _textColor.withOpacity(0.75), fontSize: 13, height: 1.3))),
                          ],
                        ),
                        if (snapshot.connectionState == ConnectionState.done &&
                            address != t("Adresse non renseignée par le commerçant", "Address not provided by merchant") &&
                            address != t("Adresse introuvable", "Address not found"))
                          _DistanceWidget(
                            address: address,
                            userPosition: _userPosition,
                            textColor: _textColor,
                            accentColor: _koudGreen,
                            isEnglish: _isEnglish,
                          ),
                      ],
                    ),
                  );
                },
              ),
              
              const SizedBox(height: 20),
              Text(t("Description", "Description"), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: _textColor)),
              const SizedBox(height: 6),
              Text(offerData['description'] ?? '', style: TextStyle(height: 1.5, fontSize: 14, color: _textColor.withOpacity(0.75))),
              
              if (pickupText.isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(color: _koudPink.withOpacity(0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: _koudPink.withOpacity(0.2))),
                  child: Row(
                    children: [
                      Icon(Icons.access_time_rounded, size: 16, color: _koudPink),
                      const SizedBox(width: 8),
                      Expanded(child: Text(pickupText, style: TextStyle(color: _koudPink, fontWeight: FontWeight.w600, fontSize: 13))),
                    ],
                  ),
                ),
              ],
              
              const SizedBox(height: 24),
              const Divider(height: 1),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t("Prix", "Price"), style: TextStyle(fontSize: 11, color: _textColor.withOpacity(0.4), fontWeight: FontWeight.w500)),
                      Text("${_formatPrice(offerData['price'])}€", style: TextStyle(color: _koudGreen, fontWeight: FontWeight.bold, fontSize: 28)),
                    ],
                  ),
                  ElevatedButton(
                    onPressed: isAvailable && !_isLoading ? () {
                      Navigator.pop(context); 
                      _showReservationDialog(offerId, offerData); 
                    } : null, 
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isAvailable ? _koudPink : Colors.grey.shade300,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
                      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
                    ),
                    child: Text(
                      isAvailable ? t("RÉSERVER", "RESERVE") : t("ÉPUISÉ", "SOLD OUT"), 
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  )
                ],
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  void _showReservationDialog(String offerId, Map<String, dynamic> offerData) {
    if (_isGuest || FirebaseAuth.instance.currentUser == null) {
      _messengerKey.currentState?.showSnackBar(
        SnackBar(content: Text(t("Veuillez créer un compte pour réserver.", "Please create an account to book.")), backgroundColor: Colors.orange)
      );
      return;
    }

    int maxQty = offerData['quantity'] ?? 1;
    int selectedQty = 1;

    showDialog(
      context: _navigatorKey.currentContext!,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: _cardColor,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Text(t("Confirmer la réservation", "Confirm Booking"), style: TextStyle(fontWeight: FontWeight.bold, color: _textColor)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t("Offre : ${offerData['title']}", "Offer: ${offerData['title']}"), style: TextStyle(color: _textColor)),
                  Text(t("Boutique : ${offerData['merchantName']}", "Shop: ${offerData['merchantName']}"), style: const TextStyle(color: Colors.grey)),
                  const SizedBox(height: 20),
                  
                  if (maxQty > 1) ...[
                    Text(t("Choisissez la quantité :", "Choose quantity:"), style: TextStyle(color: _textColor)),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          onPressed: selectedQty > 1 ? () => setStateDialog(() => selectedQty--) : null,
                          icon: const Icon(Icons.remove_circle_outline),
                          color: _koudPink,
                          iconSize: 30,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 15),
                          child: Text("$selectedQty", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: _textColor)),
                        ),
                        IconButton(
                          onPressed: selectedQty < maxQty ? () => setStateDialog(() => selectedQty++) : null,
                          icon: const Icon(Icons.add_circle_outline),
                          color: _koudGreen,
                          iconSize: 30,
                        ),
                      ],
                    ),
                  ] else ...[
                    Text(t("Quantité disponible : 1", "Available quantity: 1"), style: TextStyle(fontWeight: FontWeight.bold, color: _textColor)),
                  ],
                  
                  const SizedBox(height: 20),
                  Divider(color: Colors.grey.shade400),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: Text(t("Total à régler sur place :", "Total to pay on site:"), style: TextStyle(fontWeight: FontWeight.w600, color: _textColor))),
                      const SizedBox(width: 10),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            "${_formatPrice(offerData['price'] * selectedQty)}€",
                            style: TextStyle(fontWeight: FontWeight.bold, color: _koudGreen, fontSize: 18)
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx), 
                  child: Text(t("ANNULER", "CANCEL"), style: const TextStyle(color: Colors.grey))
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: _koudPink, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _executeReservation(offerId, offerData, selectedQty);
                  }, 
                  child: Text(t("CONFIRMER", "CONFIRM"), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))
                ),
              ],
            );
          }
        );
      }
    );
  }

  Future<void> _executeReservation(String offerId, Map<String, dynamic> offerData, int selectedQty) async {
    try {
      setState(() => _isLoading = true);
      String userId = FirebaseAuth.instance.currentUser!.uid;
      String userName = FirebaseAuth.instance.currentUser?.displayName ?? 'Client';

      await FirebaseFirestore.instance.collection('reservations').add({
        'userId': userId,
        'userName': userName,
        'merchantId': offerData['merchantId'],
        'offerId': offerId,
        'merchantName': offerData['merchantName'],
        'title': offerData['title'],
        'price': offerData['price'],
        'quantity': selectedQty,
        'totalPrice': offerData['price'] * selectedQty,
        'reservedAt': FieldValue.serverTimestamp(),
      });

      await FirebaseFirestore.instance.collection('flash_offers').doc(offerId).update({
        'quantity': FieldValue.increment(-selectedQty)
      });

      showDialog(
        context: _navigatorKey.currentContext!,
        builder: (ctx) => AlertDialog(
          backgroundColor: _cardColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              Icon(Icons.check_circle, color: _koudGreen, size: 30),
              const SizedBox(width: 10),
              Expanded(child: Text(t("Réservé !", "Booked!"), style: TextStyle(fontWeight: FontWeight.bold, color: _textColor))),
            ],
          ),
          content: Text(
            t("Vous avez réservé $selectedQty x ${offerData['title']}\n\nPrésentez-vous chez ${offerData['merchantName']} pour régler ${_formatPrice(offerData['price'] * selectedQty)}€ et récupérer votre commande.", 
              "You booked $selectedQty x ${offerData['title']}\n\nGo to ${offerData['merchantName']} to pay ${_formatPrice(offerData['price'] * selectedQty)}€ and collect your order."),
            style: TextStyle(color: _textColor)
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx), 
              child: Text("OK", style: TextStyle(color: _koudPink, fontWeight: FontWeight.bold, fontSize: 18))
            ),
          ],
        )
      );
    } catch (e) {
      _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Erreur de réservation", "Booking error")), backgroundColor: Colors.red));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _publishOffer() async {
    if (!_offerFormKey.currentState!.validate()) return;
    setState(() => _isLoading = true);

    try {
      User? user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        
        DateTime finalPickupDateTime = DateTime(
          _offerPickupDate.year,
          _offerPickupDate.month,
          _offerPickupDate.day,
          _offerPickupTime.hour,
          _offerPickupTime.minute,
        );

        await FirebaseFirestore.instance.collection('flash_offers').add({
          'merchantId': user.uid,
          'merchantName': user.displayName ?? '',
          'title': _offerTitleController.text.trim(),
          'description': _offerDescController.text.trim(),
          'price': double.tryParse(_offerPriceController.text.trim().replaceAll(',', '.')) ?? 0.0,
          'quantity': int.tryParse(_offerQuantityController.text.trim()) ?? 1,
          'pickupDateTime': Timestamp.fromDate(finalPickupDateTime),
          'createdAt': FieldValue.serverTimestamp(),
          'isActive': true,
          'category': _selectedOfferCategory ?? 'other',
        });

        _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Offre Flash publiée avec succès !", "Flash Offer published successfully!")), backgroundColor: Colors.green));
        
        _offerTitleController.clear(); 
        _offerDescController.clear(); 
        _offerPriceController.clear(); 
        _offerQuantityController.clear();
        _offerPickupDate = DateTime.now();
        _offerPickupTime = TimeOfDay.now();
        _selectedOfferCategory = null;
      }
    } catch (e) {
      _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Erreur lors de la publication.", "Error publishing offer.")), backgroundColor: Colors.red));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _updateUsername(String newName) async {
    if (newName.isEmpty) return;
    try {
      setState(() => _isLoading = true);
      User? user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await user.updateDisplayName(newName.trim());
        await FirebaseFirestore.instance.collection('users').doc(user.uid).update({'username': newName.trim()});
        _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Nom mis à jour !", "Username updated!")), backgroundColor: Colors.green));
        setState(() {}); 
      }
    } catch (e) {
      _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Erreur de mise à jour", "Update error")), backgroundColor: Colors.red));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _showEditUsernameDialog() {
    String currentName = FirebaseAuth.instance.currentUser?.displayName ?? FirebaseAuth.instance.currentUser?.email?.split('@')[0] ?? "";
    final TextEditingController nameEditCtrl = TextEditingController(text: currentName);
    showDialog(
      context: _navigatorKey.currentContext!,
      builder: (context) => AlertDialog(
        backgroundColor: _cardColor,
        title: Text(t("Modifier le nom", "Edit Name"), style: TextStyle(color: _textColor)),
        content: TextField(
          controller: nameEditCtrl, 
          style: TextStyle(color: _textColor),
          decoration: InputDecoration(hintText: t("Ton nouveau nom", "Your new name"), hintStyle: const TextStyle(color: Colors.grey)), 
          maxLength: 25
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(t("ANNULER", "CANCEL"))),
          TextButton(
            onPressed: () { Navigator.pop(context); _updateUsername(nameEditCtrl.text); }, 
            child: Text(t("ENREGISTRER", "SAVE"), style: TextStyle(color: _koudGreen, fontWeight: FontWeight.bold))
          ),
        ],
      ),
    );
  }

  Future<void> _updateUserAddress(String newAddress) async {
    try {
      setState(() => _isLoading = true);
      User? user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await FirebaseFirestore.instance.collection('users').doc(user.uid).update({'address': newAddress.trim()});
        _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Adresse mise à jour !", "Address updated!")), backgroundColor: Colors.green));
        setState(() => _userAddress = newAddress.trim()); 
      }
    } catch (e) {
      _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Erreur de mise à jour", "Update error")), backgroundColor: Colors.red));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _showEditAddressDialog() {
    final TextEditingController addressEditCtrl = TextEditingController(text: _userAddress ?? "");
    showDialog(
      context: _navigatorKey.currentContext!,
      builder: (context) => AlertDialog(
        backgroundColor: _cardColor,
        title: Text(t("Adresse de la boutique", "Shop Address"), style: TextStyle(color: _textColor)),
        content: TextField(
          controller: addressEditCtrl, 
          style: TextStyle(color: _textColor),
          decoration: InputDecoration(hintText: t("Votre adresse complète", "Your full address"), hintStyle: const TextStyle(color: Colors.grey)), 
          maxLines: 2
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(t("ANNULER", "CANCEL"))),
          TextButton(
            onPressed: () { Navigator.pop(context); _updateUserAddress(addressEditCtrl.text); }, 
            child: Text(t("ENREGISTRER", "SAVE"), style: TextStyle(color: _koudGreen, fontWeight: FontWeight.bold))
          ),
        ],
      ),
    );
  }

  Future<void> _updateMerchantProfileField(String fieldKey, String value, String successMsg) async {
    try {
      setState(() => _isLoading = true);
      User? user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await FirebaseFirestore.instance.collection('users').doc(user.uid).update({fieldKey: value.trim()});
        _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(successMsg), backgroundColor: Colors.green));
        setState(() {
          if (fieldKey == 'description') _merchantDescription = value.trim();
          if (fieldKey == 'phone') _merchantPhone = value.trim();
          if (fieldKey == 'website') _merchantWebsite = value.trim();
        });
      }
    } catch (e) {
      _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Erreur de mise à jour", "Update error")), backgroundColor: Colors.red));
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _showEditMerchantFieldDialog(String title, String hint, String fieldKey, String currentValue, {int maxLines = 1, TextInputType type = TextInputType.text}) {
    final ctrl = TextEditingController(text: currentValue);
    showDialog(
      context: _navigatorKey.currentContext!,
      builder: (context) => AlertDialog(
        backgroundColor: _cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(title, style: TextStyle(color: _textColor)),
        content: TextField(
          controller: ctrl,
          style: TextStyle(color: _textColor),
          maxLines: maxLines,
          maxLength: fieldKey == 'description' ? 300 : fieldKey == 'phone' ? 10 : 100,
          keyboardType: type,
          decoration: InputDecoration(hintText: hint, hintStyle: const TextStyle(color: Colors.grey)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(t("ANNULER", "CANCEL"))),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _updateMerchantProfileField(fieldKey, ctrl.text, t("Mis à jour !", "Updated!"));
            },
            child: Text(t("ENREGISTRER", "SAVE"), style: TextStyle(color: _koudGreen, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleFavoriteMerchant(String merchantId) async {
    if (_isGuest) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final isFav = _favoriteMerchantIds.contains(merchantId);
    setState(() {
      if (isFav) {
        _favoriteMerchantIds.remove(merchantId);
      } else {
        _favoriteMerchantIds.add(merchantId);
      }
    });
    await FirebaseFirestore.instance.collection('users').doc(user.uid).update({
      'favoriteMerchants': _favoriteMerchantIds,
    });
  }

  void _openFavoriteMerchantsPage() {
    if (_favoriteMerchantIds.isEmpty) {
      _messengerKey.currentState?.showSnackBar(
        SnackBar(content: Text(t("Aucun commerçant favori pour le moment.", "No favorite merchants yet.")), backgroundColor: Colors.orange),
      );
      return;
    }
    _navigatorKey.currentState?.push(MaterialPageRoute(
      builder: (context) => FavoriteMerchantsPage(
        favoriteMerchantIds: _favoriteMerchantIds,
        pink: _koudPink,
        green: _koudGreen,
        isEnglish: _isEnglish,
        isDarkMode: _isDarkMode,
        userPosition: _userPosition,
        onToggleFavorite: _toggleFavoriteMerchant,
      ),
    ));
  }

  void _openMerchantPublicProfile(String merchantId) {
    _navigatorKey.currentState?.push(MaterialPageRoute(
      builder: (context) => MerchantPublicProfilePage(
        merchantId: merchantId,
        pink: _koudPink,
        green: _koudGreen,
        isEnglish: _isEnglish,
        isDarkMode: _isDarkMode,
        userPosition: _userPosition,
        isFavorite: _favoriteMerchantIds.contains(merchantId),
        onToggleFavorite: () => _toggleFavoriteMerchant(merchantId),
      ),
    ));
  }


  Future<void> _deleteAccount() async {
    try {
      setState(() => _isLoading = true);
      User? user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await FirebaseFirestore.instance.collection('users').doc(user.uid).delete();
        await user.delete();
        _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Compte supprimé définitivement.", "Account permanently deleted.")), backgroundColor: Colors.orange));
        await _handleLogout();
      }
    } on FirebaseAuthException catch (e) {
      if (e.code == 'requires-recent-login') {
        _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Veuillez vous reconnecter.", "Please log in again.")), backgroundColor: Colors.red));
        await _handleLogout();
      } else {
        setState(() => _loginErrorMessage = "${t("Erreur lors de la suppression", "Error during deletion")}: ${e.message}");
      }
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _confirmDeleteAccount() {
    showDialog(
      context: _navigatorKey.currentContext!,
      builder: (context) => AlertDialog(
        backgroundColor: _cardColor,
        title: Text(t("Supprimer le compte ?", "Delete account?"), style: TextStyle(color: _textColor)),
        content: Text(t("Cette action est irréversible. Toutes vos données seront effacées.", "This action is irreversible. All your data will be erased."), style: TextStyle(color: _textColor)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(t("ANNULER", "CANCEL"))),
          TextButton(onPressed: () { Navigator.pop(context); _deleteAccount(); }, child: Text(t("SUPPRIMER", "DELETE"), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
        ],
      ),
    );
  }

  Future<void> _handleAuth() async {
    if (!_formKey.currentState!.validate()) return;
    // Capturer la valeur avant tout setState pour éviter un reset intempestif
    final bool isMerchant = _isMerchantAccount;
    setState(() { _isLoading = true; _loginErrorMessage = null; });
    try {
      if (_isRegistering) {
        if (_passwordController.text != _confirmPasswordController.text) {
          setState(() { _loginErrorMessage = t('Les mots de passe sont différents.', 'Passwords do not match.'); });
          return;
        }
        UserCredential userCredential = await FirebaseAuth.instance.createUserWithEmailAndPassword(email: _idController.text.trim(), password: _passwordController.text);
        String defaultUsername = _idController.text.trim().split('@')[0];
        await userCredential.user!.updateDisplayName(defaultUsername);
        
        await FirebaseFirestore.instance.collection('users').doc(userCredential.user!.uid).set({
          'email': _idController.text.trim(), 'username': defaultUsername, 'role': isMerchant ? 'merchant' : 'customer',
          'createdAt': FieldValue.serverTimestamp(), 'distance': _defaultDistance, 'notifications': _defaultNotifications, 'darkMode': _defaultDarkMode, 'language': _isEnglish ? 'en' : 'fr', 'address': '', 
        });
        _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Compte créé !", "Account created!")), backgroundColor: Colors.green));
        setState(() { _isRegistering = false; _resetFields(); });
        await _loadUserSettings();
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(email: _idController.text.trim(), password: _passwordController.text);
      }
    } on FirebaseAuthException catch (e) {
      setState(() { _loginErrorMessage = _getAuthErrorMessage(e.code); });
    } catch (e) {
      setState(() { _loginErrorMessage = t("Une erreur est survenue.", "An error occurred."); });
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _showChangePasswordSheet() {
    final BuildContext? navContext = _navigatorKey.currentContext;
    if (navContext == null) return;
    final TextEditingController oldPassCtrl = TextEditingController();
    final TextEditingController newPassCtrl = TextEditingController();
    final TextEditingController confirmPassCtrl = TextEditingController();
    String? sheetError; bool isUpdating = false;

    showModalBottomSheet(
      context: navContext, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => Container(
          decoration: BoxDecoration(color: _cardColor, borderRadius: const BorderRadius.vertical(top: Radius.circular(25))),
          padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom, left: 25, right: 25, top: 15),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.grey.shade400, borderRadius: BorderRadius.circular(10))),
                  const SizedBox(height: 25),
                  Text(t("Sécurité du compte", "Account Security"), style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: _textColor)),
                  const SizedBox(height: 25),
                  _buildMinimalInput(t("Ancien mot de passe", "Old password"), Icons.lock_outline, oldPassCtrl, true),
                  const SizedBox(height: 12),
                  _buildMinimalInput(t("Nouveau mot de passe", "New password"), Icons.lock_reset, newPassCtrl, true),
                  const SizedBox(height: 12),
                  _buildMinimalInput(t("Confirmer le nouveau", "Confirm new password"), Icons.check_circle_outline, confirmPassCtrl, true),
                  if (sheetError != null) ...[const SizedBox(height: 20), Text(sheetError!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold))],
                  const SizedBox(height: 30),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: _koudPink, padding: const EdgeInsets.symmetric(vertical: 18), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30))),
                      onPressed: isUpdating ? null : () async {
                        setSheetState(() => sheetError = null);
                        if (newPassCtrl.text != confirmPassCtrl.text) { setSheetState(() => sheetError = t("Les mots de passe ne correspondent pas", "Passwords do not match")); return; }
                        setSheetState(() => isUpdating = true);
                        try {
                          final user = FirebaseAuth.instance.currentUser;
                          AuthCredential credential = EmailAuthProvider.credential(email: user!.email!, password: oldPassCtrl.text);
                          await user.reauthenticateWithCredential(credential);
                          await user.updatePassword(newPassCtrl.text);
                          Navigator.pop(context);
                          _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(t("Mot de passe mis à jour !", "Password updated!")), backgroundColor: Colors.green));
                        } catch (e) {
                          setSheetState(() { isUpdating = false; sheetError = t("Erreur : vérifiez l'ancien mot de passe", "Error: check old password"); });
                        }
                      },
                      child: isUpdating ? const CircularProgressIndicator(color: Colors.white) : Text(t("METTRE À JOUR", "UPDATE NOW"), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    ),
                  ),
                  const SizedBox(height: 40), 
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _loadUserSettings() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && !_isGuest) {
      DocumentSnapshot ds = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      if (ds.exists && ds.data() != null) {
        Map<String, dynamic> data = ds.data() as Map<String, dynamic>;
        setState(() {
          _currentDistance = (data['distance'] ?? _defaultDistance).toDouble();
          _notificationsEnabled = data['notifications'] ?? _defaultNotifications;
          _isDarkMode = data['darkMode'] ?? _defaultDarkMode;
          _isMerchantAccount = data['role'] == 'merchant';
          _isEnglish = data['language'] == 'en';
          _userAddress = data['address'];
          _merchantDescription = data['description'];
          _merchantPhone = data['phone'];
          _merchantWebsite = data['website'];
          _favoriteMerchantIds = List<String>.from(data['favoriteMerchants'] ?? []);
        });
      }
    }
  }

  Future<void> _updateSetting(String key, dynamic value) async {
    if (_isGuest) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) await FirebaseFirestore.instance.collection('users').doc(user.uid).update({key: value});
  }

  Future<void> _handleLogout() async {
    await FirebaseAuth.instance.signOut();
    _resetFields();
    setState(() { 
      _isLoggedIn = false; _isGuest = false; _currentIndex = 0;
      _currentDistance = _defaultDistance; _isDarkMode = _defaultDarkMode; _notificationsEnabled = _defaultNotifications; _userAddress = null;
      _merchantDescription = null; _merchantPhone = null; _merchantWebsite = null; _favoriteMerchantIds = [];
    });
  }

  void _resetFields() => setState(() { _loginErrorMessage = null; _idController.clear(); _passwordController.clear(); _confirmPasswordController.clear(); _isMerchantAccount = false; _formKey.currentState?.reset(); });
  void _invalidateFlashDistanceCache() => setState(() { _flashDistanceCache.clear(); _flashShowBeyondRadius = false; });
  void _clearError() => _loginErrorMessage != null ? setState(() => _loginErrorMessage = null) : null;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey, scaffoldMessengerKey: _messengerKey, debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: _isDarkMode ? Brightness.dark : Brightness.light, 
        primaryColor: _koudPink, 
        scaffoldBackgroundColor: _isDarkMode ? _koudBlack : _koudBg,
        cardColor: _cardColor,
      ),
      home: (_isLoggedIn || _isGuest) ? _buildMainApp() : _buildLoginPage(),
    );
  }

  Widget _buildLoginPage() {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 20),
            child: Form(
              key: _formKey,
              child: Column(
                children: [
                  Image.asset('assets/logo_koudpousse.png', height: 120),
                  const SizedBox(height: 10),
                  Text(_isRegistering ? t("Crée ton compte !", "Create your account!") : t("Le coup de pouce local qui profite à tous !", "The local boost that benefits everyone!"), textAlign: TextAlign.center, style: TextStyle(color: _textColor.withOpacity(0.7), fontSize: 15, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 30),
                  if (_isRegistering) ...[
                    Row(children: [
                      _buildRoleCard(title: t("Consommateur", "Customer"), icon: Icons.person_outline, isSelected: !_isMerchantAccount, onTap: () => setState(() => _isMerchantAccount = false), activeColor: _koudGreen),
                      const SizedBox(width: 15),
                      _buildRoleCard(title: t("Commerçant", "Merchant"), icon: Icons.storefront, isSelected: _isMerchantAccount, onTap: () => setState(() => _isMerchantAccount = true), activeColor: _koudPink),
                    ]),
                    const SizedBox(height: 25),
                  ],
                  _buildMinimalInput("Email", Icons.email_outlined, _idController, false),
                  const SizedBox(height: 15),
                  _buildMinimalInput(t("Mot de passe", "Password"), Icons.lock_outline, _passwordController, true),
                  if (_isRegistering) ...[
                    const SizedBox(height: 15),
                    _buildMinimalInput(t("Confirmer le mot de passe", "Confirm password"), Icons.lock_reset, _confirmPasswordController, true),
                  ],
                  if (_loginErrorMessage != null) ...[
                    const SizedBox(height: 20),
                    Container(padding: const EdgeInsets.all(12), width: double.infinity, decoration: BoxDecoration(color: Colors.red.shade900.withOpacity(0.1), borderRadius: BorderRadius.circular(15), border: Border.all(color: Colors.redAccent.withOpacity(0.3))), child: Text(_loginErrorMessage!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 13))),
                  ],
                  const SizedBox(height: 30),
                  _buildActionButton(),
                  const SizedBox(height: 15),
                  if (!_isRegistering) TextButton(onPressed: () { setState(() { _isGuest = true; _isLoggedIn = false; }); }, child: Text(t("Découvrir en tant qu'invité", "Discover as a guest"), style: TextStyle(color: _textColor.withOpacity(0.6), decoration: TextDecoration.underline))),
                  _buildSwitchAuthRow(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMainApp() {
    return Scaffold(
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, title: const Text("KOUDPOUSSE", style: TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFF9A8D4), fontSize: 24)), centerTitle: true),
      body: _currentIndex == 2 ? _buildProfilePage() : _buildOtherPages(),
      bottomNavigationBar: BottomNavigationBar(
        backgroundColor: _cardColor,
        currentIndex: _currentIndex, onTap: (index) => setState(() => _currentIndex = index), selectedItemColor: _koudPink, unselectedItemColor: Colors.grey,
        items: [
          BottomNavigationBarItem(icon: const Icon(Icons.map_outlined), label: t("Carte", "Map")), 
          BottomNavigationBarItem(icon: const Icon(Icons.bolt), label: t("Flash", "Flash")), 
          BottomNavigationBarItem(icon: const Icon(Icons.person), label: t("Profil", "Profile"))
        ],
      ),
    );
  }

  Widget _buildOtherPages() {
    if (_currentIndex == 1) {
      return _buildFlashPage();
    }
    // Index 0 → Carte interactive
    return OsmMapPage(
      userPosition: _userPosition,
      currentDistance: _currentDistance,
      isMerchant: _isMerchantAccount,
      isEnglish: _isEnglish,
      isDarkMode: _isDarkMode,
      favoriteMerchantIds: _favoriteMerchantIds,
    );
  }

  void _showCategoryFilterSheet() => _showFilterSheet();

  void _showFilterSheet() {
    Set<String> tempSelection = Set.from(_flashFilterCategories);
    String tempSortMode = _flashSortMode;

    showModalBottomSheet(
      context: _navigatorKey.currentContext!,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => DefaultTabController(
          length: 2,
          child: Container(
            decoration: BoxDecoration(
              color: _cardColor,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(25)),
            ),
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Handle
                  Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(10)))),
                  const SizedBox(height: 16),
                  // Onglets
                  Container(
                    decoration: BoxDecoration(
                      color: _isDarkMode ? Colors.white.withOpacity(0.07) : Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: TabBar(
                      indicator: BoxDecoration(
                        color: _koudPink,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      labelColor: Colors.white,
                      unselectedLabelColor: _textColor.withOpacity(0.6),
                      labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      dividerColor: Colors.transparent,
                      tabs: [
                        Tab(text: t("Catégories", "Categories")),
                        Tab(text: t("Trier par", "Sort by")),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Contenu des onglets
                  SizedBox(
                    height: 260,
                    child: TabBarView(
                      children: [
                        // ── Onglet Catégories ──
                        SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(t("Filtrer par catégorie", "Filter by category"), style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: _textColor)),
                                  if (tempSelection.isNotEmpty)
                                    GestureDetector(
                                      onTap: () => setSheetState(() => tempSelection.clear()),
                                      child: Text(t("Tout effacer", "Clear all"), style: TextStyle(color: _koudPink, fontSize: 13, fontWeight: FontWeight.w600)),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Column(
                                children: _categories.map((cat) {
                                  final key = cat["key"] as String;
                                  final label = _isEnglish ? cat["en"] as String : cat["fr"] as String;
                                  final isSelected = tempSelection.contains(key);
                                  return GestureDetector(
                                    onTap: () => setSheetState(() {
                                      if (isSelected) tempSelection.remove(key); else tempSelection.add(key);
                                    }),
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 150),
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                                      decoration: BoxDecoration(
                                        color: isSelected ? _koudPink : (_isDarkMode ? Colors.white.withOpacity(0.04) : Colors.grey.shade50),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(color: isSelected ? _koudPink : (_isDarkMode ? Colors.white12 : Colors.grey.withOpacity(0.2))),
                                      ),
                                      child: Row(
                                        children: [
                                          Text(label, style: TextStyle(color: isSelected ? Colors.white : _textColor, fontWeight: isSelected ? FontWeight.bold : FontWeight.w500, fontSize: 14)),
                                          const Spacer(),
                                          if (isSelected) const Icon(Icons.check_circle_rounded, size: 18, color: Colors.white),
                                        ],
                                      ),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                        // ── Onglet Trier par ──
                        SingleChildScrollView(
                          child: Column(
                            children: [
                              _buildSortOption(setSheetState, tempSortMode, 'none', Icons.apps_rounded, t("Par défaut", "Default"), (v) => tempSortMode = v),
                              _buildSortOption(setSheetState, tempSortMode, 'favorites', Icons.favorite_rounded, t("Commerçants favoris", "Favorite merchants"), (v) => tempSortMode = v),
                              _buildSortOption(setSheetState, tempSortMode, 'price_asc', Icons.arrow_upward_rounded, t("Prix croissant", "Price: low to high"), (v) => tempSortMode = v),
                              _buildSortOption(setSheetState, tempSortMode, 'price_desc', Icons.arrow_downward_rounded, t("Prix décroissant", "Price: high to low"), (v) => tempSortMode = v),
                              _buildSortOption(setSheetState, tempSortMode, 'distance', Icons.near_me_rounded, t("Distance croissante", "Nearest first"), (v) => tempSortMode = v),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Bouton appliquer
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _koudPink,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      ),
                      onPressed: () {
                        setState(() {
                          _flashFilterCategories = tempSelection;
                          _flashSortMode = tempSortMode;
                        });
                        Navigator.pop(context);
                      },
                      child: Text(
                        t("Appliquer", "Apply"),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSortOption(StateSetter setSheetState, String current, String value, IconData icon, String label, void Function(String) onSelect) {
    final isSelected = current == value;
    return GestureDetector(
      onTap: () => setSheetState(() => onSelect(value)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        decoration: BoxDecoration(
          color: isSelected ? _koudPink : (_isDarkMode ? Colors.white.withOpacity(0.04) : Colors.grey.shade50),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: isSelected ? _koudPink : (_isDarkMode ? Colors.white12 : Colors.grey.withOpacity(0.2))),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: isSelected ? Colors.white : _textColor.withOpacity(0.5)),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: TextStyle(color: isSelected ? Colors.white : _textColor, fontWeight: isSelected ? FontWeight.bold : FontWeight.w500, fontSize: 14))),
            if (isSelected) const Icon(Icons.check_circle_rounded, size: 18, color: Colors.white),
          ],
        ),
      ),
    );
  }

  Widget _buildFlashPage() {
    if (_isGuest || !_isMerchantAccount) {
      return StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance.collection('flash_offers').orderBy('createdAt', descending: true).snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final allDocs = snapshot.data!.docs;

          // Supprimer automatiquement les offres expirées (pickupDateTime dépassé)
          final now = DateTime.now();
          for (final d in allDocs) {
            final data = d.data() as Map<String, dynamic>;
            final pickupTs = data['pickupDateTime'] as Timestamp?;
            if (pickupTs != null && pickupTs.toDate().isBefore(now)) {
              d.reference.delete();
            }
          }

          // Filtrer par catégorie(s) et recherche
          bool _matchesFilters(QueryDocumentSnapshot d) {
            final data = d.data() as Map<String, dynamic>;
            // Exclure les offres expirées
            final pickupTs = data['pickupDateTime'] as Timestamp?;
            if (pickupTs != null && pickupTs.toDate().isBefore(now)) return false;
            final matchCat = _flashFilterCategories.isEmpty || _flashFilterCategories.contains(data['category'] ?? 'other');
            final q = _flashSearchQuery.toLowerCase().trim();
            final matchSearch = q.isEmpty ||
                (data['title'] ?? '').toString().toLowerCase().contains(q) ||
                (data['merchantName'] ?? '').toString().toLowerCase().contains(q) ||
                (data['description'] ?? '').toString().toLowerCase().contains(q);
            // Filtrer par commerçants favoris si actif
            if (_flashSortMode == 'favorites') {
              final mid = (data['merchantId'] ?? '') as String;
              if (!_favoriteMerchantIds.contains(mid)) return false;
            }
            return matchCat && matchSearch;
          }

          // Calculer les distances manquantes en arriere-plan
          for (final d in allDocs) {
            final data = d.data() as Map<String, dynamic>;
            final mid = (data['merchantId'] ?? '') as String;
            if (mid.isNotEmpty && !_flashDistanceCache.containsKey(mid) && _userPosition != null) {
              _flashDistanceCache[mid] = null; // marquer en cours
              _getDistanceToMerchant(mid);
            }
          }

          // Separer dans le rayon / hors rayon
          final docsInRadius = allDocs.where((d) {
            if (!_matchesFilters(d)) return false;
            final data = d.data() as Map<String, dynamic>;
            final mid = (data['merchantId'] ?? '') as String;
            if (_userPosition == null) return true; // pas de GPS = tout afficher
            final dist = _flashDistanceCache[mid];
            if (dist == null) return true; // distance pas encore calculee = inclure par defaut
            return dist <= _currentDistance;
          }).toList();

          final docsBeyond = allDocs.where((d) {
            if (!_matchesFilters(d)) return false;
            final data = d.data() as Map<String, dynamic>;
            final mid = (data['merchantId'] ?? '') as String;
            if (_userPosition == null) return false;
            final dist = _flashDistanceCache[mid];
            if (dist == null) return false;
            return dist > _currentDistance;
          }).toList();

          // Appliquer le tri
          void _sortDocs(List docs) {
            if (_flashSortMode == 'price_asc') {
              docs.sort((a, b) {
                final pa = ((a.data() as Map<String, dynamic>)['price'] as num?)?.toDouble() ?? 0;
                final pb = ((b.data() as Map<String, dynamic>)['price'] as num?)?.toDouble() ?? 0;
                return pa.compareTo(pb);
              });
            } else if (_flashSortMode == 'price_desc') {
              docs.sort((a, b) {
                final pa = ((a.data() as Map<String, dynamic>)['price'] as num?)?.toDouble() ?? 0;
                final pb = ((b.data() as Map<String, dynamic>)['price'] as num?)?.toDouble() ?? 0;
                return pb.compareTo(pa);
              });
            } else if (_flashSortMode == 'distance') {
              docs.sort((a, b) {
                final ma = ((a.data() as Map<String, dynamic>)['merchantId'] ?? '') as String;
                final mb = ((b.data() as Map<String, dynamic>)['merchantId'] ?? '') as String;
                final da = _flashDistanceCache[ma] ?? double.maxFinite;
                final db = _flashDistanceCache[mb] ?? double.maxFinite;
                return da.compareTo(db);
              });
            }
          }
          _sortDocs(docsInRadius);
          final docs = docsInRadius;

          return Column(
            children: [
              // ── Barre de recherche + bouton filtre ──
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: _cardColor,
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: _isDarkMode ? null : [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 8, offset: const Offset(0, 2))],
                          border: _isDarkMode ? Border.all(color: Colors.white.withOpacity(0.07)) : null,
                        ),
                        child: TextField(
                          controller: _searchController,
                          style: TextStyle(color: _textColor, fontSize: 14),
                          onChanged: (val) => setState(() => _flashSearchQuery = val),
                          decoration: InputDecoration(
                            hintText: t("Rechercher...", "Search..."),
                            hintStyle: TextStyle(color: _textColor.withOpacity(0.35), fontSize: 14),
                            prefixIcon: Icon(Icons.search_rounded, color: _textColor.withOpacity(0.4), size: 20),
                            suffixIcon: _flashSearchQuery.isNotEmpty
                                ? GestureDetector(
                                    onTap: () { _searchController.clear(); setState(() => _flashSearchQuery = ''); },
                                    child: Icon(Icons.close_rounded, color: _textColor.withOpacity(0.4), size: 18),
                                  )
                                : null,
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    // ── Bouton filtre ──
                    GestureDetector(
                      onTap: () => _showFilterSheet(),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: (_flashFilterCategories.isNotEmpty || _flashSortMode != 'none') ? _koudPink : _cardColor,
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: _isDarkMode ? null : [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 8, offset: const Offset(0, 2))],
                          border: _isDarkMode ? Border.all(color: (_flashFilterCategories.isNotEmpty || _flashSortMode != 'none') ? _koudPink : Colors.white.withOpacity(0.07)) : null,
                        ),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Icon(
                              Icons.tune_rounded,
                              color: (_flashFilterCategories.isNotEmpty || _flashSortMode != 'none') ? Colors.white : _textColor.withOpacity(0.6),
                              size: 22,
                            ),
                            if (_flashFilterCategories.isNotEmpty || _flashSortMode != 'none')
                              Positioned(
                                top: -6, right: -6,
                                child: Container(
                                  width: 16, height: 16,
                                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                                  child: Center(
                                    child: Icon(Icons.check, size: 10, color: _koudPink),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // ── Résumé des filtres actifs ──
              if (_flashFilterCategories.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: _flashFilterCategories.map((key) {
                            final catMap = _categories.firstWhere((c) => c['key'] == key, orElse: () => _categories.last);
                            final label = _isEnglish ? catMap['en'] as String : catMap['fr'] as String;
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(color: _koudPink.withOpacity(0.12), borderRadius: BorderRadius.circular(20)),
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                Text(label, style: TextStyle(color: _koudPink, fontSize: 12, fontWeight: FontWeight.w600)),
                                const SizedBox(width: 4),
                                GestureDetector(
                                  onTap: () => setState(() => _flashFilterCategories.remove(key)),
                                  child: Icon(Icons.close_rounded, size: 13, color: _koudPink),
                                ),
                              ]),
                            );
                          }).toList(),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => setState(() => _flashFilterCategories.clear()),
                        child: Text(t("Tout effacer", "Clear all"), style: TextStyle(color: _textColor.withOpacity(0.4), fontSize: 12)),
                      ),
                    ],
                  ),
                ),

              if (docs.isEmpty)
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _flashSearchQuery.isNotEmpty ? Icons.search_off_rounded : Icons.flash_on,
                          size: 70, color: Colors.grey.shade300,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _flashSearchQuery.isNotEmpty
                              ? t("Aucun résultat pour \"$_flashSearchQuery\"", "No results for \"$_flashSearchQuery\"")
                              : _flashFilterCategories.isNotEmpty
                                  ? t("Aucune offre dans ces catégories.", "No offers in these categories.")
                                  : t("Aucune offre pour le moment !", "No offers right now!"),
                          style: TextStyle(fontSize: 15, color: Colors.grey.shade400, fontWeight: FontWeight.w500),
                          textAlign: TextAlign.center,
                        ),
                        if (_flashSearchQuery.isNotEmpty || _flashFilterCategories.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          GestureDetector(
                            onTap: () { _searchController.clear(); setState(() { _flashSearchQuery = ''; _flashFilterCategories.clear(); }); },
                            child: Text(t("Effacer les filtres", "Clear filters"), style: TextStyle(color: _koudPink, fontWeight: FontWeight.w600, fontSize: 13)),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    itemCount: docsInRadius.length + (docsBeyond.isNotEmpty ? 1 : 0) + (_flashShowBeyondRadius ? docsBeyond.length : 0),
                    itemBuilder: (context, index) {
                      // ── Bouton "Afficher plus loin" entre les deux sections ──
                      if (index == docsInRadius.length && docsBeyond.isNotEmpty) {
                        return GestureDetector(
                          onTap: () => setState(() => _flashShowBeyondRadius = !_flashShowBeyondRadius),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Row(
                              children: [
                                Expanded(child: Divider(color: _textColor.withOpacity(0.12))),
                                const SizedBox(width: 10),
                                Text(
                                  _flashShowBeyondRadius
                                      ? t("Masquer les offres plus loin (${docsBeyond.length})", "Hide farther offers (${docsBeyond.length})")
                                      : t("Afficher plus loin (${docsBeyond.length})", "Show farther offers (${docsBeyond.length})"),
                                  style: TextStyle(fontSize: 12, color: _textColor.withOpacity(0.45), fontStyle: FontStyle.italic),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  _flashShowBeyondRadius ? Icons.expand_less : Icons.expand_more,
                                  size: 16, color: _textColor.withOpacity(0.4),
                                ),
                                const SizedBox(width: 10),
                                Expanded(child: Divider(color: _textColor.withOpacity(0.12))),
                              ],
                            ),
                          ),
                        );
                      }

                      // Choisir le bon doc selon la section
                      final docIndex = index < docsInRadius.length ? index : index - docsInRadius.length - 1;
                      final docsList = index < docsInRadius.length ? docsInRadius : docsBeyond;
                      final data = docsList[docIndex].data() as Map<String, dynamic>;
                      final String offerId = docsList[docIndex].id;
                      final int qty = data['quantity'] ?? 0;
                      final bool isAvailable = qty > 0;
                      final bool isBeyond = index >= docsInRadius.length;

                      String pickupText = "";
                      Timestamp? pickupTs = data['pickupDateTime'] as Timestamp?;
                      if (pickupTs != null) {
                        DateTime dt = pickupTs.toDate();
                        String minute = dt.minute.toString().padLeft(2, '0');
                        pickupText = t("À récupérer le ${dt.day}/${dt.month}/${dt.year} à ${dt.hour}h$minute", 
                                       "Pick up on ${dt.day}/${dt.month}/${dt.year} at ${dt.hour}:$minute");
                      }

                      final String catKey = data['category'] ?? 'other';
                      final catMap = _categories.firstWhere((c) => c['key'] == catKey, orElse: () => _categories.last);
                      final String catLabel = _isEnglish ? catMap['en'] as String : catMap['fr'] as String;

                      return Opacity(
                        opacity: isBeyond ? 0.6 : 1.0,
                        child: Card(
                        color: _cardColor,
                        margin: const EdgeInsets.only(bottom: 15),
                        elevation: _isDarkMode ? 0 : 2,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: _isDarkMode ? BorderSide(color: Colors.white.withOpacity(0.05)) : BorderSide.none),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => _showOfferDetails(offerId, data, isAvailable, pickupText),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: Text(data['title'] ?? '', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: _textColor), maxLines: 1, overflow: TextOverflow.ellipsis)),
                                    const SizedBox(width: 10),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: _koudGreen.withOpacity(0.12),
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Text("${_formatPrice(data['price'])}€", style: TextStyle(color: _koudGreen, fontWeight: FontWeight.bold, fontSize: 15)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Icon(Icons.storefront, size: 13, color: Colors.grey.shade400),
                                    const SizedBox(width: 4),
                                    Text(data['merchantName'] ?? '', style: TextStyle(color: _textColor.withOpacity(0.45), fontSize: 12)),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(color: _koudPink.withOpacity(0.1), borderRadius: BorderRadius.circular(20)),
                                      child: Text(catLabel, style: TextStyle(color: _koudPink, fontSize: 11, fontWeight: FontWeight.w600)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Text(data['description'] ?? '', style: TextStyle(color: _textColor.withOpacity(0.7), fontSize: 13, height: 1.4), maxLines: 2, overflow: TextOverflow.ellipsis),
                                
                                if (pickupText.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Row(children: [
                                    Icon(Icons.access_time_rounded, size: 14, color: _koudPink.withOpacity(0.8)),
                                    const SizedBox(width: 5),
                                    Expanded(child: Text(pickupText, style: TextStyle(color: _koudPink.withOpacity(0.8), fontWeight: FontWeight.w500, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis)),
                                  ]),
                                ],

                                _OfferDistanceRow(merchantId: data['merchantId'], userPosition: _userPosition, accentColor: _koudGreen, isEnglish: _isEnglish),
                                  
                                const SizedBox(height: 12),
                                const Divider(height: 1),
                                const SizedBox(height: 12),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(children: [
                                      Icon(Icons.inventory_2_outlined, size: 14, color: isAvailable ? (qty <= 3 ? Colors.orange : _textColor.withOpacity(0.5)) : Colors.red),
                                      const SizedBox(width: 5),
                                      Text(
                                        t("Reste : $qty", "Left: $qty"),
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                          color: isAvailable ? (qty <= 3 ? Colors.orange : _textColor.withOpacity(0.6)) : Colors.red,
                                        ),
                                      ),
                                    ]),
                                    ElevatedButton(
                                      onPressed: isAvailable && !_isLoading ? () => _showReservationDialog(offerId, data) : null, 
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: isAvailable ? _koudPink : Colors.grey.shade300,
                                        foregroundColor: Colors.white,
                                        elevation: 0,
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                                      ),
                                      child: Text(isAvailable ? t("RÉSERVER", "RESERVE") : t("ÉPUISÉ", "SOLD OUT"), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                                    )
                                  ],
                                )
                              ],
                            ),
                          ),
                        ),
                      ),
                      );
                    },
                  ),
                ),
            ],
          );
        },
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Form(
        key: _offerFormKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [Icon(Icons.campaign, color: _koudPink, size: 30), const SizedBox(width: 10), Text(t("Nouvelle offre Flash", "New Flash Offer"), style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: _textColor))]),
            const SizedBox(height: 25),
            _buildMinimalInput(t("Titre (ex: Lot croissants)", "Title (e.g. Croissants)"), Icons.local_offer_outlined, _offerTitleController, false),
            const SizedBox(height: 15),
            _buildMinimalInput(t("Description", "Description"), Icons.description_outlined, _offerDescController, false),
            const SizedBox(height: 15),

            // ── Sélecteur de catégorie (menu déroulant) ──
            DropdownButtonFormField<String>(
              value: _selectedOfferCategory,
              validator: (val) => val == null ? t("Choisissez une catégorie", "Please choose a category") : null,
              decoration: InputDecoration(
                prefixIcon: Icon(Icons.category_outlined, color: _koudGreen, size: 20),
                labelText: t("Catégorie", "Category"),
                labelStyle: const TextStyle(color: Colors.grey),
                filled: true,
                fillColor: _cardColor,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide(color: Colors.grey.withOpacity(0.3))),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide(color: Colors.grey.withOpacity(0.3))),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide(color: _koudGreen, width: 1.5)),
                errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: const BorderSide(color: Colors.redAccent)),
                focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: const BorderSide(color: Colors.redAccent, width: 1.5)),
              ),
              dropdownColor: _cardColor,
              style: TextStyle(color: _textColor),
              icon: Icon(Icons.keyboard_arrow_down, color: _koudGreen),
              onChanged: (val) => setState(() => _selectedOfferCategory = val),
              items: _categories.map((cat) {
                final key = cat['key'] as String;
                final label = _isEnglish ? cat['en'] as String : cat['fr'] as String;
                return DropdownMenuItem<String>(
                  value: key,
                  child: Text(label, style: TextStyle(color: _textColor)),
                );
              }).toList(),
            ),
            const SizedBox(height: 15),

            Row(children: [
              Expanded(child: _buildMinimalInput(t("Prix (€)", "Price (€)"), Icons.euro_outlined, _offerPriceController, false, type: const TextInputType.numberWithOptions(decimal: true))),
              const SizedBox(width: 15),
              Expanded(child: _buildMinimalInput(t("Qté dispo", "Qty available"), Icons.production_quantity_limits, _offerQuantityController, false, type: TextInputType.number)),
            ]),
            const SizedBox(height: 25),
            
            Text(t("Date et heure de retrait / prestation :", "Pickup / Service Date and Time:"), style: TextStyle(fontWeight: FontWeight.w600, color: _textColor)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _selectDate,
                    icon: Icon(Icons.calendar_today, color: _koudPink, size: 18),
                    label: Text(
                      "${_offerPickupDate.day}/${_offerPickupDate.month}/${_offerPickupDate.year}",
                      style: TextStyle(color: _textColor),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: _cardColor,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                      side: BorderSide(color: Colors.grey.withOpacity(0.3)),
                    ),
                  ),
                ),
                const SizedBox(width: 15),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _selectTime,
                    icon: Icon(Icons.access_time, color: _koudPink, size: 18),
                    label: Text(
                      "${_offerPickupTime.hour}h${_offerPickupTime.minute.toString().padLeft(2, '0')}",
                      style: TextStyle(color: _textColor),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: _cardColor,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                      side: BorderSide(color: Colors.grey.withOpacity(0.3)),
                    ),
                  ),
                ),
              ],
            ),
            
            const SizedBox(height: 40),
            SizedBox(
              width: double.infinity, height: 55,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: _koudPink, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                onPressed: _isLoading ? null : _publishOffer,
                child: _isLoading ? const CircularProgressIndicator(color: Colors.white) : Text(t("PUBLIER L'OFFRE", "PUBLISH OFFER"), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
              ),
            )
          ],
        ),
      ),
    );
  }

  Widget _buildProfilePage() {
    String currentDisplayName = _isGuest ? t("Mode Invité", "Guest Mode") : (FirebaseAuth.instance.currentUser?.displayName ?? FirebaseAuth.instance.currentUser?.email?.split('@')[0] ?? t("Utilisateur", "User"));
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Column(
        children: [
          _buildProfileHeader(),
          const SizedBox(height: 15),
          GestureDetector(
            onTap: _isGuest ? null : () => _showEditUsernameDialog(),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(currentDisplayName, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: _textColor)),
                if (!_isGuest) ...[const SizedBox(width: 8), Icon(Icons.edit, size: 18, color: _isMerchantAccount ? _koudPink : _koudGreen)],
              ],
            ),
          ),
          const SizedBox(height: 8),
          _buildRoleBadge(),
          const SizedBox(height: 30),

          if (!_isMerchantAccount) ...[
            _buildSectionTitle(t("Réglages Radar", "Radar Settings")),
            _buildDistanceCard(),
            const SizedBox(height: 25),
          ],

          _buildSectionTitle(t("Mon Activité", "My Activity")),
          if (_isMerchantAccount && !_isGuest)
            _buildMenuTile(Icons.list_alt, t("Mes offres publiées", "My published offers"), () {
               _navigatorKey.currentState?.push(MaterialPageRoute(builder: (context) => MyOffersPage(merchantId: FirebaseAuth.instance.currentUser!.uid, pink: _koudPink, isEnglish: _isEnglish, isDarkMode: _isDarkMode)));
            }),
          
          if (!_isGuest)
            _buildMenuTile(Icons.history, t("Historique des réservations", "Booking history"), () {
              _navigatorKey.currentState?.push(MaterialPageRoute(
                builder: (context) => BookingHistoryPage(
                  userId: FirebaseAuth.instance.currentUser!.uid, 
                  isMerchant: _isMerchantAccount,
                  green: _koudGreen, 
                  isEnglish: _isEnglish,
                  isDarkMode: _isDarkMode
                )
              ));
            }),
            
          if (!_isMerchantAccount && !_isGuest)
            _buildMenuTile(Icons.favorite_border, t("Commerçants favoris", "Favorite merchants"), () => _openFavoriteMerchantsPage(),
              trailing: _favoriteMerchantIds.isNotEmpty
                ? Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: _koudPink.withOpacity(0.15), borderRadius: BorderRadius.circular(10)), child: Text("${_favoriteMerchantIds.length}", style: TextStyle(color: _koudPink, fontWeight: FontWeight.bold, fontSize: 13)))
                : null
            ),
            
          const SizedBox(height: 25),

          _buildSectionTitle(t("Préférences régionales", "Regional Preferences")),
          _buildMenuTile(Icons.language, t("Changer la langue", "Change Language"), () {
              setState(() { _isEnglish = !_isEnglish; _updateSetting('language', _isEnglish ? 'en' : 'fr'); });
              _messengerKey.currentState?.showSnackBar(SnackBar(content: Text(_isEnglish ? "Language set to English" : "Langue réglée sur Français")));
          }, trailing: Text(_isEnglish ? "EN" : "FR", style: const TextStyle(color: Colors.grey, fontWeight: FontWeight.bold))),
          const SizedBox(height: 25),

          _buildSectionTitle(t("Paramètres du compte", "Account Settings")),
          
          // ── Bloc profil commerçant (description, téléphone, site web) ──
          if (!_isGuest && _isMerchantAccount) ...[
            _buildMerchantProfileBlock(),
            const SizedBox(height: 8),
          ],

          _buildMenuTile(Icons.alternate_email, "Email", null, trailing: _isGuest ? Text(t("Non connecté", "Not logged in"), style: const TextStyle(fontSize: 12, color: Colors.grey)) : Container(constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.45), child: Text(FirebaseAuth.instance.currentUser?.email ?? "", style: const TextStyle(fontSize: 12, color: Colors.grey), overflow: TextOverflow.ellipsis, maxLines: 1, textAlign: TextAlign.right))),
          
          if (!_isGuest && _isMerchantAccount) ...[
            _buildMenuTile(
              Icons.location_on_outlined, t("Adresse de la boutique", "Shop Address"), () => _showEditAddressDialog(),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.35),
                    child: Text((_userAddress != null && _userAddress!.isNotEmpty) ? _userAddress! : t("Non renseignée", "Not set"), style: const TextStyle(fontSize: 12, color: Colors.grey), overflow: TextOverflow.ellipsis)
                  ),
                  const SizedBox(width: 8), Icon(Icons.edit, size: 16, color: _koudPink),
                ]
              )
            ),
          ],

          if (!_isGuest) ...[
            _buildMenuTile(Icons.lock_reset, t("Changer le mot de passe", "Change password"), () => _showChangePasswordSheet()),
            _buildMenuTile(Icons.delete_forever_outlined, t("Supprimer mon compte", "Delete my account"), () => _confirmDeleteAccount(), textColor: Colors.red),
          ],
          const SizedBox(height: 25),

          _buildSectionTitle(t("Préférences d'affichage", "Display Preferences")),
          _buildMenuTile(Icons.dark_mode_outlined, t("Thème Sombre", "Dark Mode"), null, trailing: Switch(value: _isDarkMode, activeColor: _koudPink, onChanged: (v) { setState(() => _isDarkMode = v); _updateSetting('darkMode', v); })),
          _buildMenuTile(Icons.notifications_none, "Notifications", null, trailing: Switch(value: _notificationsEnabled, activeColor: _koudGreen, onChanged: (v) { setState(() => _notificationsEnabled = v); _updateSetting('notifications', v); })),
          const SizedBox(height: 25),

          _buildSectionTitle(t("Légal et support", "Legal & Support")),
          _buildMenuTile(Icons.help_outline, t("Centre d'aide / Contact", "Help Center / Contact"), () { _navigatorKey.currentState?.push(MaterialPageRoute(builder: (context) => HelpCenterPage(pink: _koudPink, green: _koudGreen, isEnglish: _isEnglish, isDarkMode: _isDarkMode))); }),
          _buildMenuTile(Icons.info_outline, t("À propos de Koudpousse", "About Koudpousse"), () { _navigatorKey.currentState?.push(MaterialPageRoute(builder: (context) => AboutPage(pink: _koudPink, green: _koudGreen, isEnglish: _isEnglish, isDarkMode: _isDarkMode))); }),
          const SizedBox(height: 30),

          _buildLogoutButton(),
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _buildProfileHeader() { return Container(padding: const EdgeInsets.all(4), decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: _isGuest ? Colors.grey : (_isMerchantAccount ? _koudPink : _koudGreen), width: 3)), child: CircleAvatar(radius: 50, backgroundColor: _cardColor, child: Icon(Icons.person, size: 60, color: _isGuest ? Colors.grey : (_isMerchantAccount ? _koudPink : _koudGreen)))); }
  Widget _buildRoleBadge() { String label = _isEnglish ? "GUEST" : "INVITÉ"; Color col = Colors.grey; if (!_isGuest) { label = _isMerchantAccount ? t("COMMERÇANT", "MERCHANT") : t("CONSOMMATEUR", "CUSTOMER"); col = _isMerchantAccount ? _koudPink : _koudGreen; } return Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), decoration: BoxDecoration(color: col.withOpacity(0.1), borderRadius: BorderRadius.circular(20), border: Border.all(color: col.withOpacity(0.5))), child: Text(label, style: TextStyle(color: col, fontWeight: FontWeight.bold, fontSize: 12))); }
  Widget _buildDistanceCard() { return Card(elevation: _isDarkMode ? 0 : 2, color: _cardColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: _isDarkMode ? BorderSide(color: Colors.white.withOpacity(0.05)) : BorderSide.none), child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(t("Distance de recherche", "Search distance"), style: TextStyle(fontWeight: FontWeight.w600, color: _textColor)), Text("${(_currentDistance / 1000).toStringAsFixed(1)} km", style: TextStyle(color: _koudGreen, fontWeight: FontWeight.bold))]), Slider(value: _currentDistance, min: 500, max: 5000, divisions: 9, activeColor: _koudGreen, onChanged: (v) => setState(() => _currentDistance = v), onChangeEnd: (v) { _updateSetting('distance', v); _invalidateFlashDistanceCache(); })]))); }
  Widget _buildSectionTitle(String t) { return Padding(padding: const EdgeInsets.only(left: 10, bottom: 10), child: Align(alignment: Alignment.centerLeft, child: Text(t.toUpperCase(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey)))); }
  Widget _buildMenuTile(IconData i, String t, VoidCallback? onTap, {Widget? trailing, Color? textColor}) { return Card(elevation: _isDarkMode ? 0 : 1, color: _cardColor, margin: const EdgeInsets.only(bottom: 8), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15), side: _isDarkMode ? BorderSide(color: Colors.white.withOpacity(0.05)) : BorderSide.none), child: ListTile(leading: Icon(i, color: textColor ?? (_isDarkMode ? Colors.white70 : _koudBlack.withOpacity(0.7)), size: 22), title: Text(t, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: textColor ?? _textColor)), trailing: trailing ?? (onTap != null ? const Icon(Icons.chevron_right, size: 20, color: Colors.grey) : null), onTap: onTap)); }
  Widget _buildLogoutButton() { return SizedBox(width: double.infinity, child: ElevatedButton(onPressed: _handleLogout, style: ElevatedButton.styleFrom(backgroundColor: _koudPink.withOpacity(0.2), foregroundColor: _koudPink, elevation: 0, padding: const EdgeInsets.symmetric(vertical: 15), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15))), child: Text(_isGuest ? t("S'INSCRIRE / SE CONNECTER", "SIGN UP / LOGIN") : t("SE DÉCONNECTER", "LOGOUT"), style: const TextStyle(fontWeight: FontWeight.bold)))); }
  Widget _buildMinimalInput(String hint, IconData icon, TextEditingController controller, bool isPassword, {TextInputType type = TextInputType.text}) { return TextFormField(controller: controller, obscureText: isPassword, keyboardType: type, style: TextStyle(color: _textColor), onChanged: (_) => _clearError(), decoration: InputDecoration(hintText: hint, hintStyle: const TextStyle(color: Colors.grey), prefixIcon: Icon(icon, color: _koudGreen), filled: true, fillColor: _cardColor, enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide(color: _isDarkMode ? Colors.white24 : _koudGreen.withOpacity(0.3))), focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide(color: _koudGreen, width: 2))), validator: (val) => (val == null || val.isEmpty) ? "" : null); }
  Widget _buildActionButton() { return GestureDetector(onTap: _isLoading ? null : _handleAuth, child: Container(height: 60, width: double.infinity, decoration: BoxDecoration(color: _isLoading ? Colors.grey : (_isRegistering && _isMerchantAccount ? _koudPink : _koudGreen), borderRadius: BorderRadius.circular(30)), child: Center(child: _isLoading ? const CircularProgressIndicator(color: Colors.white) : Text(_isRegistering ? t("CRÉER MON COMPTE", "CREATE MY ACCOUNT") : t("SE CONNECTER", "LOGIN"), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))))); }
  Widget _buildSwitchAuthRow() { return Row(mainAxisAlignment: MainAxisAlignment.center, children: [Text(_isRegistering ? t("Déjà un compte ?", "Already have an account?") : t("Pas encore de compte ?", "No account yet?"), style: TextStyle(color: _textColor)), TextButton(onPressed: () { _resetFields(); setState(() => _isRegistering = !_isRegistering); }, child: Text(_isRegistering ? t("Se connecter", "Login") : t("S'inscrire", "Sign up"), style: TextStyle(color: _koudPink, fontWeight: FontWeight.bold)))]); }
  Widget _buildRoleCard({required String title, required IconData icon, required bool isSelected, required VoidCallback onTap, required Color activeColor}) { return Expanded(child: GestureDetector(onTap: onTap, child: AnimatedContainer(duration: const Duration(milliseconds: 200), padding: const EdgeInsets.symmetric(vertical: 15), decoration: BoxDecoration(color: isSelected ? activeColor : _cardColor, borderRadius: BorderRadius.circular(20), border: Border.all(color: isSelected ? activeColor : (_isDarkMode ? Colors.white24 : Colors.grey.withOpacity(0.2)), width: 2)), child: Column(children: [Icon(icon, color: isSelected ? Colors.white : Colors.grey, size: 28), const SizedBox(height: 5), Text(title, style: TextStyle(color: isSelected ? Colors.white : Colors.grey, fontWeight: FontWeight.bold, fontSize: 12))])))); }

  Widget _buildMerchantProfileBlock() {
    return Card(
      elevation: _isDarkMode ? 0 : 1,
      color: _cardColor,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: _isDarkMode ? BorderSide(color: Colors.white.withOpacity(0.05)) : BorderSide.none,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.storefront, color: _koudPink, size: 20),
              const SizedBox(width: 8),
              Text(t("Profil public de la boutique", "Shop Public Profile"), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: _textColor)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: _koudPink.withOpacity(0.1), borderRadius: BorderRadius.circular(10)),
                child: Text(t("Visible clients", "Visible to customers"), style: TextStyle(color: _koudPink, fontSize: 10, fontWeight: FontWeight.bold)),
              ),
            ]),
            const SizedBox(height: 14),

            // Description
            GestureDetector(
              onTap: () => _showEditMerchantFieldDialog(
                t("Description de la boutique", "Shop Description"),
                t("Présentez votre boutique, vos spécialités...", "Describe your shop, specialities..."),
                'description',
                _merchantDescription ?? '',
                maxLines: 5,
              ),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _isDarkMode ? Colors.white.withOpacity(0.04) : _koudPink.withOpacity(0.04),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _isDarkMode ? Colors.white12 : _koudPink.withOpacity(0.15)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.description_outlined, size: 18, color: _koudPink),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        (_merchantDescription != null && _merchantDescription!.isNotEmpty)
                            ? _merchantDescription!
                            : t("Ajouter une description...", "Add a description..."),
                        style: TextStyle(
                          color: (_merchantDescription != null && _merchantDescription!.isNotEmpty) ? _textColor : Colors.grey,
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ),
                    Icon(Icons.edit, size: 14, color: _koudPink.withOpacity(0.6)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Téléphone
            _buildMerchantInfoRow(
              icon: Icons.phone_outlined,
              label: t("Téléphone", "Phone"),
              value: _merchantPhone,
              placeholder: t("Ajouter un numéro...", "Add a phone number..."),
              onTap: () => _showEditMerchantFieldDialog(
                t("Numéro de téléphone", "Phone Number"),
                "ex: 06 12 34 56 78",
                'phone',
                _merchantPhone ?? '',
                type: TextInputType.phone,
              ),
            ),
            const SizedBox(height: 8),

            // Site web
            _buildMerchantInfoRow(
              icon: Icons.language_outlined,
              label: t("Site web", "Website"),
              value: _merchantWebsite,
              placeholder: t("Ajouter un site web...", "Add a website..."),
              onTap: () => _showEditMerchantFieldDialog(
                t("Site web", "Website"),
                "ex: www.maboutique.fr",
                'website',
                _merchantWebsite ?? '',
                type: TextInputType.url,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMerchantInfoRow({required IconData icon, required String label, required String? value, required String placeholder, required VoidCallback onTap}) {
    final hasValue = value != null && value.isNotEmpty;
    return GestureDetector(
      onTap: onTap,
      child: Row(
        children: [
          Icon(icon, size: 18, color: hasValue ? _koudGreen : Colors.grey),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              hasValue ? value! : placeholder,
              style: TextStyle(color: hasValue ? _textColor : Colors.grey, fontSize: 13),
            ),
          ),
          Icon(Icons.edit, size: 14, color: Colors.grey.withOpacity(0.6)),
        ],
      ),
    );
  }

} // end of _KoudpousseAppState

// ─────────────────────────────────────────────────────────────
//  PAGE : Profil public d'un commerçant
// ─────────────────────────────────────────────────────────────
class MerchantPublicProfilePage extends StatelessWidget {
  final String merchantId;
  final Color pink;
  final Color green;
  final bool isEnglish;
  final bool isDarkMode;
  final Position? userPosition;
  final bool isFavorite;
  final VoidCallback onToggleFavorite;

  const MerchantPublicProfilePage({
    super.key,
    required this.merchantId,
    required this.pink,
    required this.green,
    required this.isEnglish,
    required this.isDarkMode,
    required this.userPosition,
    required this.isFavorite,
    required this.onToggleFavorite,
  });

  String t(String fr, String en) => isEnglish ? en : fr;

  @override
  Widget build(BuildContext context) {
    Color bgColor = isDarkMode ? const Color(0xFF121212) : const Color(0xFFFDF2F8);
    Color cardColor = isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;
    Color textColor = isDarkMode ? Colors.white : const Color(0xFF1A1A1A);

    return Scaffold(
      backgroundColor: bgColor,
      body: FutureBuilder<DocumentSnapshot>(
        future: FirebaseFirestore.instance.collection('users').doc(merchantId).get(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (!snapshot.data!.exists) {
            return Center(child: Text(t("Commerçant introuvable", "Merchant not found"), style: TextStyle(color: textColor)));
          }
          final data = snapshot.data!.data() as Map<String, dynamic>;
          final name = data['username'] ?? data['email']?.toString().split('@')[0] ?? '?';
          final description = data['description']?.toString() ?? '';
          final phone = data['phone']?.toString() ?? '';
          final website = data['website']?.toString() ?? '';
          final address = data['address']?.toString() ?? '';

          return CustomScrollView(
            slivers: [
              SliverAppBar(
                expandedHeight: 160,
                pinned: true,
                backgroundColor: isDarkMode ? const Color(0xFF1E1E1E) : Colors.white,
                iconTheme: IconThemeData(color: textColor),
                actions: [
                  IconButton(
                    icon: Icon(isFavorite ? Icons.favorite : Icons.favorite_border, color: pink),
                    tooltip: t("Favori", "Favorite"),
                    onPressed: onToggleFavorite,
                  ),
                  const SizedBox(width: 8),
                ],
                flexibleSpace: FlexibleSpaceBar(
                  background: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [pink.withOpacity(0.2), bgColor],
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(height: 50),
                        CircleAvatar(
                          radius: 36,
                          backgroundColor: pink.withOpacity(0.15),
                          child: Icon(Icons.storefront, size: 40, color: pink),
                        ),
                        const SizedBox(height: 10),
                        Text(name, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: textColor)),
                        Container(
                          margin: const EdgeInsets.only(top: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(color: green.withOpacity(0.1), borderRadius: BorderRadius.circular(10)),
                          child: Text(t("COMMERÇANT", "MERCHANT"), style: TextStyle(color: green, fontWeight: FontWeight.bold, fontSize: 10)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Description
                      if (description.isNotEmpty) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(18),
                            border: isDarkMode ? Border.all(color: Colors.white.withOpacity(0.05)) : null,
                            boxShadow: isDarkMode ? null : [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8)],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [Icon(Icons.format_quote, color: pink, size: 18), const SizedBox(width: 6), Text(t("À propos", "About"), style: TextStyle(fontWeight: FontWeight.bold, color: textColor, fontSize: 14))]),
                              const SizedBox(height: 10),
                              Text(description, style: TextStyle(color: textColor.withOpacity(0.8), height: 1.5, fontSize: 14)),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      // Infos de contact
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: cardColor,
                          borderRadius: BorderRadius.circular(18),
                          border: isDarkMode ? Border.all(color: Colors.white.withOpacity(0.05)) : null,
                          boxShadow: isDarkMode ? null : [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8)],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t("Infos pratiques", "Practical Info"), style: TextStyle(fontWeight: FontWeight.bold, color: textColor, fontSize: 14)),
                            const SizedBox(height: 14),
                            if (address.isNotEmpty)
                              _buildInfoRow(Icons.location_on_outlined, address, green, textColor),
                            if (address.isNotEmpty) const SizedBox(height: 10),
                            if (phone.isNotEmpty)
                              _buildInfoRow(Icons.phone_outlined, phone, green, textColor),
                            if (phone.isNotEmpty) const SizedBox(height: 10),
                            if (website.isNotEmpty)
                              _buildWebsiteRow(website, green, textColor),
                            if (address.isEmpty && phone.isEmpty && website.isEmpty)
                              Text(t("Aucune information de contact renseignée.", "No contact information provided."), style: const TextStyle(color: Colors.grey, fontSize: 13)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Distance
                      if (address.isNotEmpty && userPosition != null)
                        _DistanceWidget(address: address, userPosition: userPosition, textColor: textColor, accentColor: green, isEnglish: isEnglish),

                      const SizedBox(height: 20),

                      // ── Mini-carte (uniquement ce commerçant) ──
                      if (address.isNotEmpty) ...[
                        Text(t("Localisation", "Location"), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: textColor)),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: SizedBox(
                            height: 200,
                            child: OsmMapPage(
                              userPosition: userPosition,
                              currentDistance: 5000,
                              isMerchant: false,
                              isEnglish: isEnglish,
                              isDarkMode: isDarkMode,
                              filterMerchantId: merchantId,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],

                      // Offres actives du commerçant
                      Text(t("Offres Flash actives", "Active Flash Offers"), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: textColor)),
                      const SizedBox(height: 10),

                      StreamBuilder<QuerySnapshot>(
                        stream: FirebaseFirestore.instance.collection('flash_offers')
                            .where('merchantId', isEqualTo: merchantId)
                            .where('isActive', isEqualTo: true)
                            .snapshots(),
                        builder: (context, offerSnap) {
                          if (!offerSnap.hasData) return const Center(child: CircularProgressIndicator());
                          final nowTs = DateTime.now();
                          final offers = offerSnap.data!.docs.where((d) {
                            final ddata = d.data() as Map<String, dynamic>;
                            final qty = ddata['quantity'] ?? 0;
                            if (qty <= 0) return false;
                            // Exclure les offres dont la date de retrait est passée
                            final pts = ddata['pickupDateTime'] as Timestamp?;
                            if (pts != null && pts.toDate().isBefore(nowTs)) return false;
                            return true;
                          }).toList();
                          if (offers.isEmpty) {
                            return Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(16)),
                              child: Center(child: Text(t("Aucune offre active pour le moment.", "No active offers right now."), style: const TextStyle(color: Colors.grey))),
                            );
                          }
                          return Column(
                            children: offers.map((doc) {
                              final od = doc.data() as Map<String, dynamic>;
                              final isAvailable = (od['quantity'] ?? 0) > 0;
                              // Récupérer le texte de retrait
                              String pickupText = '';
                              final pickupTs = od['pickupDateTime'] as Timestamp?;
                              if (pickupTs != null) {
                                final dt = pickupTs.toDate();
                                pickupText = t("Retrait le ${dt.day}/${dt.month}/${dt.year} à ${dt.hour}h${dt.minute.toString().padLeft(2, '0')}", "Pickup on ${dt.day}/${dt.month}/${dt.year} at ${dt.hour}:${dt.minute.toString().padLeft(2, '0')}");
                              }
                              return GestureDetector(
                                onTap: () {
                                  // Ouvre le même bottom sheet de réservation que depuis Flash
                                  _showOfferDetailsFromProfile(context, doc.id, od, isAvailable, pickupText, cardColor, textColor);
                                },
                                child: Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: cardColor,
                                    borderRadius: BorderRadius.circular(16),
                                    border: isDarkMode ? Border.all(color: Colors.white.withOpacity(0.05)) : Border.all(color: green.withOpacity(0.15)),
                                    boxShadow: isDarkMode ? null : [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8)],
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(od['title'] ?? '', style: TextStyle(fontWeight: FontWeight.bold, color: textColor)),
                                            if (od['description'] != null) Text(od['description'], style: TextStyle(color: textColor.withOpacity(0.6), fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
                                            if (pickupText.isNotEmpty) ...[
                                              const SizedBox(height: 4),
                                              Text(pickupText, style: TextStyle(color: textColor.withOpacity(0.5), fontSize: 11)),
                                            ],
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Text("${_fmtPrice(od['price'])}€", style: TextStyle(color: green, fontWeight: FontWeight.bold, fontSize: 16)),
                                          Text(t("Reste : ${od['quantity']}", "Left: ${od['quantity']}"), style: const TextStyle(color: Colors.grey, fontSize: 11)),
                                          const SizedBox(height: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                            decoration: BoxDecoration(
                                              color: isAvailable ? green.withOpacity(0.12) : Colors.grey.withOpacity(0.1),
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              isAvailable ? t("Réserver", "Book") : t("Épuisé", "Sold out"),
                                              style: TextStyle(color: isAvailable ? green : Colors.grey, fontWeight: FontWeight.bold, fontSize: 11),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          );
                        },
                      ),
                      const SizedBox(height: 30),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Ouvre le bottom sheet de réservation depuis le profil commerçant
  void _showOfferDetailsFromProfile(BuildContext context, String offerId, Map<String, dynamic> offerData, bool isAvailable, String pickupText, Color cardColor, Color textColor) {
    if (!isAvailable) return;
    int selectedQty = 1;
    final int maxQty = (offerData['quantity'] as int?) ?? 1;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setModalState) => Container(
          decoration: BoxDecoration(color: cardColor, borderRadius: const BorderRadius.vertical(top: Radius.circular(25))),
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom + 20, left: 25, right: 25, top: 15),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.grey.shade400, borderRadius: BorderRadius.circular(10)))),
              const SizedBox(height: 20),
              Text(offerData['title'] ?? '', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: textColor)),
              const SizedBox(height: 6),
              if ((offerData['description'] ?? '').toString().isNotEmpty)
                Text(offerData['description'], style: TextStyle(color: textColor.withOpacity(0.7), fontSize: 14)),
              const SizedBox(height: 16),
              if (pickupText.isNotEmpty)
                Row(children: [Icon(Icons.access_time, size: 16, color: pink), const SizedBox(width: 6), Text(pickupText, style: TextStyle(color: textColor.withOpacity(0.7), fontSize: 13))]),
              const SizedBox(height: 16),
              // Sélecteur de quantité
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(t("Quantité", "Quantity"), style: TextStyle(fontWeight: FontWeight.w600, color: textColor)),
                  Row(
                    children: [
                      IconButton(
                        icon: Icon(Icons.remove_circle_outline, color: pink),
                        onPressed: selectedQty > 1 ? () => setModalState(() => selectedQty--) : null,
                      ),
                      Text('$selectedQty', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textColor)),
                      IconButton(
                        icon: Icon(Icons.add_circle_outline, color: pink),
                        onPressed: selectedQty < maxQty ? () => setModalState(() => selectedQty++) : null,
                      ),
                    ],
                  ),
                  Text("${_fmtPrice(offerData['price'] * selectedQty)}€", style: TextStyle(fontWeight: FontWeight.bold, color: green, fontSize: 18)),
                ],
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: pink, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                  onPressed: () async {
                    Navigator.pop(ctx);
                    try {
                      final user = FirebaseAuth.instance.currentUser;
                      if (user == null) return;
                      await FirebaseFirestore.instance.collection('reservations').add({
                        'userId': user.uid,
                        'userName': user.displayName ?? 'Client',
                        'merchantId': offerData['merchantId'],
                        'offerId': offerId,
                        'merchantName': offerData['merchantName'],
                        'title': offerData['title'],
                        'price': offerData['price'],
                        'quantity': selectedQty,
                        'totalPrice': offerData['price'] * selectedQty,
                        'reservedAt': FieldValue.serverTimestamp(),
                      });
                      await FirebaseFirestore.instance.collection('flash_offers').doc(offerId).update({'quantity': FieldValue.increment(-selectedQty)});
                      if (context.mounted) {
                        showDialog(
                          context: context,
                          builder: (d) => AlertDialog(
                            backgroundColor: cardColor,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            title: Row(children: [Icon(Icons.check_circle, color: green, size: 28), const SizedBox(width: 10), Expanded(child: Text(t("Réservé !", "Booked!"), style: TextStyle(color: textColor, fontWeight: FontWeight.bold)))]),
                            content: Text(t("Réservation confirmée.\nPrésentez-vous chez ${offerData['merchantName']} pour régler ${_fmtPrice(offerData['price'] * selectedQty)}€.", "Booking confirmed.\nGo to ${offerData['merchantName']} to pay ${_fmtPrice(offerData['price'] * selectedQty)}€."), style: TextStyle(color: textColor)),
                            actions: [TextButton(onPressed: () => Navigator.pop(d), child: Text("OK", style: TextStyle(color: pink, fontWeight: FontWeight.bold, fontSize: 16)))],
                          ),
                        );
                      }
                    } catch (_) {}
                  },
                  child: Text(t("RÉSERVER", "BOOK"), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoRow(IconData icon, String text, Color accentColor, Color textColor) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: accentColor),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(color: textColor, fontSize: 13, height: 1.4))),
      ],
    );
  }

  Widget _buildWebsiteRow(String url, Color accentColor, Color textColor) {
    return GestureDetector(
      onTap: () async {
        String target = url.trim();
        if (!target.startsWith('http://') && !target.startsWith('https://')) {
          target = 'https://$target';
        }
        final uri = Uri.tryParse(target);
        if (uri == null) return;
        try {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        } catch (_) {
          try {
            await launchUrl(uri, mode: LaunchMode.platformDefault);
          } catch (_) {}
        }
      },
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.language_outlined, size: 18, color: accentColor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              url,
              style: TextStyle(
                color: accentColor,
                fontSize: 13,
                height: 1.4,
                decoration: TextDecoration.underline,
                decorationColor: accentColor,
              ),
            ),
          ),
          Icon(Icons.open_in_new, size: 14, color: accentColor.withOpacity(0.7)),
        ],
      ),
    );
  }
}

/// Formate un prix : retire le .0 si le prix est rond (ex: 5.0 → "5", 5.50 → "5.5").
String _fmtPrice(dynamic price) {
  final double p = (price as num).toDouble();
  if (p == p.truncateToDouble()) return p.toInt().toString();
  return p.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '');
}

// ─────────────────────────────────────────────────────────────
//  PAGE : Commerçants Favoris
// ─────────────────────────────────────────────────────────────
class FavoriteMerchantsPage extends StatefulWidget {
  final List<String> favoriteMerchantIds;
  final Color pink;
  final Color green;
  final bool isEnglish;
  final bool isDarkMode;
  final Position? userPosition;
  final Future<void> Function(String merchantId) onToggleFavorite;

  const FavoriteMerchantsPage({
    super.key,
    required this.favoriteMerchantIds,
    required this.pink,
    required this.green,
    required this.isEnglish,
    required this.isDarkMode,
    required this.userPosition,
    required this.onToggleFavorite,
  });

  @override
  State<FavoriteMerchantsPage> createState() => _FavoriteMerchantsPageState();
}

class _FavoriteMerchantsPageState extends State<FavoriteMerchantsPage> {
  String t(String fr, String en) => widget.isEnglish ? en : fr;

  @override
  Widget build(BuildContext context) {
    Color bgColor = widget.isDarkMode ? const Color(0xFF121212) : const Color(0xFFFDF2F8);
    Color cardColor = widget.isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;
    Color textColor = widget.isDarkMode ? Colors.white : const Color(0xFF1A1A1A);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: textColor),
        title: Text(t("Commerçants favoris", "Favorite Merchants"), style: TextStyle(fontWeight: FontWeight.bold, color: textColor)),
        centerTitle: true,
      ),
      body: widget.favoriteMerchantIds.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.favorite_border, size: 80, color: Colors.grey.shade300),
                  const SizedBox(height: 20),
                  Text(t("Aucun favori pour le moment.", "No favorites yet."), style: const TextStyle(color: Colors.grey, fontSize: 16)),
                  const SizedBox(height: 8),
                  Text(t("Explorez des commerçants et ajoutez-les ici !", "Explore merchants and add them here!"), style: const TextStyle(color: Colors.grey, fontSize: 13), textAlign: TextAlign.center),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: widget.favoriteMerchantIds.length,
              itemBuilder: (context, index) {
                final merchantId = widget.favoriteMerchantIds[index];
                return FutureBuilder<DocumentSnapshot>(
                  future: FirebaseFirestore.instance.collection('users').doc(merchantId).get(),
                  builder: (context, snapshot) {
                    if (!snapshot.hasData) {
                      return Card(color: cardColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)), margin: const EdgeInsets.only(bottom: 10), child: const ListTile(title: LinearProgressIndicator()));
                    }
                    if (!snapshot.data!.exists) return const SizedBox.shrink();
                    final data = snapshot.data!.data() as Map<String, dynamic>;
                    final name = data['username'] ?? data['email']?.toString().split('@')[0] ?? '?';
                    final address = data['address']?.toString() ?? '';
                    final description = data['description']?.toString() ?? '';

                    return Card(
                      color: cardColor,
                      elevation: widget.isDarkMode ? 0 : 2,
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: widget.isDarkMode ? BorderSide(color: Colors.white.withOpacity(0.05)) : BorderSide(color: widget.green.withOpacity(0.12)),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () {
                          Navigator.push(context, MaterialPageRoute(
                            builder: (_) => MerchantPublicProfilePage(
                              merchantId: merchantId,
                              pink: widget.pink,
                              green: widget.green,
                              isEnglish: widget.isEnglish,
                              isDarkMode: widget.isDarkMode,
                              userPosition: widget.userPosition,
                              isFavorite: true,
                              onToggleFavorite: () async {
                                await widget.onToggleFavorite(merchantId);
                                if (context.mounted) setState(() {});
                              },
                            ),
                          ));
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 26,
                                backgroundColor: widget.pink.withOpacity(0.1),
                                child: Icon(Icons.storefront, color: widget.pink, size: 26),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(name, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: textColor)),
                                    if (description.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(description, style: TextStyle(color: textColor.withOpacity(0.6), fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
                                    ],
                                    if (address.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Row(children: [Icon(Icons.location_on, size: 12, color: widget.green), const SizedBox(width: 3), Expanded(child: Text(address, style: const TextStyle(color: Colors.grey, fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis))]),
                                    ],
                                  ],
                                ),
                              ),
                              Column(
                                children: [
                                  IconButton(
                                    icon: Icon(Icons.favorite, color: widget.pink, size: 22),
                                    tooltip: t("Retirer des favoris", "Remove from favorites"),
                                    onPressed: () async {
                                      await widget.onToggleFavorite(merchantId);
                                      if (context.mounted) setState(() {});
                                    },
                                  ),
                                  const Icon(Icons.chevron_right, color: Colors.grey, size: 18),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
    );
  }
}

/// Affiche la distance calculée à partir d'une adresse textuelle.
/// Utilisé dans le bottom sheet de détail d'une offre.
class _DistanceWidget extends StatefulWidget {
  final String address;
  final Position? userPosition;
  final Color textColor;
  final Color accentColor;
  final bool isEnglish;

  const _DistanceWidget({
    required this.address,
    required this.userPosition,
    required this.textColor,
    required this.accentColor,
    required this.isEnglish,
  });

  @override
  State<_DistanceWidget> createState() => _DistanceWidgetState();
}

class _DistanceWidgetState extends State<_DistanceWidget> {
  double? _distance;
  bool _loading = true;

  String t(String fr, String en) => widget.isEnglish ? en : fr;

  @override
  void initState() {
    super.initState();
    _computeDistance();
  }

  Future<void> _computeDistance() async {
    if (widget.userPosition == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      List<Location> locations = await locationFromAddress(widget.address);
      if (locations.isNotEmpty) {
        double meters = Geolocator.distanceBetween(
          widget.userPosition!.latitude,
          widget.userPosition!.longitude,
          locations.first.latitude,
          locations.first.longitude,
        );
        setState(() { _distance = meters; _loading = false; });
      } else {
        setState(() => _loading = false);
      }
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  String _formatDistance(double meters) {
    return meters < 1000
        ? "${meters.toStringAsFixed(0)} m"
        : "${(meters / 1000).toStringAsFixed(1)} km";
  }

  @override
  Widget build(BuildContext context) {
    if (widget.userPosition == null) return const SizedBox.shrink();
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          children: [
            Icon(Icons.directions_walk, size: 16, color: widget.accentColor),
            const SizedBox(width: 6),
            Text(t("Calcul de la distance...", "Calculating distance..."),
                style: const TextStyle(color: Colors.grey, fontSize: 13)),
          ],
        ),
      );
    }
    if (_distance == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(Icons.directions_walk, size: 16, color: widget.accentColor),
          const SizedBox(width: 6),
          Text(
            t("À ${_formatDistance(_distance!)} de vous", "${_formatDistance(_distance!)} from you"),
            style: TextStyle(color: widget.accentColor, fontWeight: FontWeight.w600, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
//  WIDGET : distance sur la carte dans la liste Flash
// ─────────────────────────────────────────────────────────────

/// Récupère l'adresse du commerçant depuis Firestore puis calcule la distance.
/// Utilisé sur chaque carte d'offre dans la liste.
class _OfferDistanceRow extends StatefulWidget {
  final String merchantId;
  final Position? userPosition;
  final Color accentColor;
  final bool isEnglish;

  const _OfferDistanceRow({
    required this.merchantId,
    required this.userPosition,
    required this.accentColor,
    required this.isEnglish,
  });

  @override
  State<_OfferDistanceRow> createState() => _OfferDistanceRowState();
}

class _OfferDistanceRowState extends State<_OfferDistanceRow> {
  double? _distance;
  bool _done = false;

  String t(String fr, String en) => widget.isEnglish ? en : fr;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.userPosition == null) { setState(() => _done = true); return; }
    try {
      final doc = await FirebaseFirestore.instance.collection('users').doc(widget.merchantId).get();
      if (!doc.exists) { setState(() => _done = true); return; }
      final address = (doc.data() as Map<String, dynamic>)['address']?.toString().trim() ?? '';
      if (address.isEmpty) { setState(() => _done = true); return; }

      List<Location> locations = await locationFromAddress(address);
      if (locations.isNotEmpty) {
        double meters = Geolocator.distanceBetween(
          widget.userPosition!.latitude,
          widget.userPosition!.longitude,
          locations.first.latitude,
          locations.first.longitude,
        );
        setState(() { _distance = meters; _done = true; });
      } else {
        setState(() => _done = true);
      }
    } catch (_) {
      setState(() => _done = true);
    }
  }

  String _formatDistance(double meters) {
    return meters < 1000
        ? "${meters.toStringAsFixed(0)} m"
        : "${(meters / 1000).toStringAsFixed(1)} km";
  }

  @override
  Widget build(BuildContext context) {
    if (!_done || _distance == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Icon(Icons.near_me, size: 14, color: widget.accentColor),
          const SizedBox(width: 4),
          Text(
            t("À ${_formatDistance(_distance!)}", "${_formatDistance(_distance!)} away"),
            style: TextStyle(color: widget.accentColor, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

// --- HISTORIQUE DES RÉSERVATIONS ---
class BookingHistoryPage extends StatelessWidget {
  final String userId;
  final bool isMerchant;
  final Color green;
  final bool isEnglish;
  final bool isDarkMode;
  
  const BookingHistoryPage({
    super.key, 
    required this.userId, 
    required this.isMerchant, 
    required this.green, 
    required this.isEnglish,
    required this.isDarkMode,
  });

  String t(String fr, String en) => isEnglish ? en : fr;

  @override
  Widget build(BuildContext context) {
    Color cardColor = isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;
    Color textColor = isDarkMode ? Colors.white : const Color(0xFF1A1A1A);

    return Scaffold(
      backgroundColor: isDarkMode ? const Color(0xFF121212) : const Color(0xFFFDF2F8),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: textColor),
        title: Text(t("Historique", "Booking History"), style: TextStyle(fontWeight: FontWeight.bold, color: textColor)),
        centerTitle: true,
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance.collection('reservations')
          .where(isMerchant ? 'merchantId' : 'userId', isEqualTo: userId)
          .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
             return Center(child: Text(t("Une erreur est survenue.", "An error occurred."), style: TextStyle(color: textColor)));
          }
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          
          var docs = snapshot.data!.docs;
          if (docs.isEmpty) return Center(child: Text(t("Aucune réservation.", "No bookings yet."), style: const TextStyle(color: Colors.grey, fontSize: 16)));
          
          docs.sort((a, b) {
            Timestamp? tA = (a.data() as Map<String, dynamic>)['reservedAt'] as Timestamp?;
            Timestamp? tB = (b.data() as Map<String, dynamic>)['reservedAt'] as Timestamp?;
            if (tA == null && tB == null) return 0;
            if (tA == null) return 1;
            if (tB == null) return -1;
            return tB.compareTo(tA);
          });

          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: docs.length,
            itemBuilder: (context, index) {
              final data = docs[index].data() as Map<String, dynamic>;
              
              int qty = data['quantity'] ?? 1;
              double totalPrice = data['totalPrice'] ?? data['price'] ?? 0.0;
              
              String displaySubtitle = isMerchant 
                  ? t("Client : ${data['userName'] ?? 'Inconnu'} \nQté : $qty", "Client: ${data['userName'] ?? 'Unknown'} \nQty: $qty")
                  : t("Chez ${data['merchantName']} \nQté : $qty", "At ${data['merchantName']} \nQty: $qty");

              return Card(
                color: cardColor,
                margin: const EdgeInsets.only(bottom: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15), side: isDarkMode ? BorderSide(color: Colors.white.withOpacity(0.05)) : BorderSide.none),
                child: ListTile(
                  leading: Icon(Icons.check_circle, color: green, size: 35),
                  title: Text(data['title'] ?? '', style: TextStyle(fontWeight: FontWeight.bold, color: textColor)),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(displaySubtitle, style: TextStyle(color: textColor.withOpacity(0.7))),
                  ),
                  trailing: SizedBox(
                    width: 80,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text("${_fmtPrice(totalPrice)}€", style: TextStyle(color: green, fontWeight: FontWeight.bold, fontSize: 16)),
                      ),
                    ),
                  ),
                  isThreeLine: true,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// --- PAGE : MES OFFRES (POUR LE COMMERÇANT) ---
class MyOffersPage extends StatelessWidget {
  final String merchantId;
  final Color pink;
  final bool isEnglish;
  final bool isDarkMode;

  const MyOffersPage({super.key, required this.merchantId, required this.pink, required this.isEnglish, required this.isDarkMode});

  String t(String fr, String en) => isEnglish ? en : fr;

  @override
  Widget build(BuildContext context) {
    Color cardColor = isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;
    Color textColor = isDarkMode ? Colors.white : const Color(0xFF1A1A1A);

    return Scaffold(
      backgroundColor: isDarkMode ? const Color(0xFF121212) : const Color(0xFFFDF2F8),
      appBar: AppBar(
        backgroundColor: Colors.transparent, elevation: 0, iconTheme: IconThemeData(color: textColor),
        title: Text(t("Mes Offres", "My Offers"), style: TextStyle(fontWeight: FontWeight.bold, color: textColor)), centerTitle: true
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance.collection('flash_offers').where('merchantId', isEqualTo: merchantId).snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final docs = snapshot.data!.docs;
          if (docs.isEmpty) return Center(child: Text(t("Aucune offre publiée", "No offers posted yet"), style: const TextStyle(color: Colors.grey, fontSize: 16)));
          
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: docs.length,
            itemBuilder: (context, index) {
              final data = docs[index].data() as Map<String, dynamic>;
              
              String pickupText = "";
              Timestamp? pickupTs = data['pickupDateTime'] as Timestamp?;
              if (pickupTs != null) {
                DateTime dt = pickupTs.toDate();
                pickupText = "\n${t("Retrait :", "Pickup:")} ${dt.day}/${dt.month}/${dt.year} à ${dt.hour}h${dt.minute.toString().padLeft(2, '0')}";
              }

              return Card(
                color: cardColor,
                margin: const EdgeInsets.only(bottom: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15), side: isDarkMode ? BorderSide(color: Colors.white.withOpacity(0.05)) : BorderSide.none),
                child: ListTile(
                  title: Text(data['title'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text("${_fmtPrice(data['price'])}€ - ${t("Qté:", "Qty:")} ${data['quantity']}$pickupText", style: TextStyle(color: textColor.withOpacity(0.7))),
                  isThreeLine: pickupText.isNotEmpty,
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red), 
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          backgroundColor: cardColor,
                          title: Text(t("Supprimer ?", "Delete?"), style: TextStyle(color: textColor)),
                          content: Text(t("Voulez-vous retirer cette offre ?", "Do you want to remove this offer?"), style: TextStyle(color: textColor)),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t("ANNULER", "CANCEL"))),
                            TextButton(
                              onPressed: () { docs[index].reference.delete(); Navigator.pop(ctx); }, 
                              child: Text(t("SUPPRIMER", "DELETE"), style: const TextStyle(color: Colors.red))
                            ),
                          ],
                        )
                      );
                    }
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
//  PAGE RADAR – carte + liste filtrée par distance
// ─────────────────────────────────────────────────────────────

class RadarPage extends StatefulWidget {
  final Position? userPosition;
  final double currentDistance;
  final bool isDarkMode;
  final bool isEnglish;
  final Color koudPink;
  final Color koudGreen;
  final Color cardColor;
  final Color textColor;

  const RadarPage({
    super.key,
    required this.userPosition,
    required this.currentDistance,
    required this.isDarkMode,
    required this.isEnglish,
    required this.koudPink,
    required this.koudGreen,
    required this.cardColor,
    required this.textColor,
  });

  @override
  State<RadarPage> createState() => _RadarPageState();
}

class _RadarPageState extends State<RadarPage> {
  // Cache : merchantId -> (adresse, distanceEnMètres, lat, lng)
  final Map<String, _MerchantGeoData> _geoCache = {};
  bool _showBeyondRadius = false;

  String t(String fr, String en) => widget.isEnglish ? en : fr;

  Future<_MerchantGeoData?> _getMerchantGeo(String merchantId) async {
    if (_geoCache.containsKey(merchantId)) return _geoCache[merchantId];
    try {
      final doc = await FirebaseFirestore.instance.collection('users').doc(merchantId).get();
      if (!doc.exists) return null;
      final data = doc.data() as Map<String, dynamic>;
      final address = data['address']?.toString().trim() ?? '';
      if (address.isEmpty) return null;
      if (widget.userPosition == null) return _MerchantGeoData(address: address, distanceMeters: null, lat: null, lng: null);
      final locations = await locationFromAddress(address);
      if (locations.isEmpty) return null;
      final lat = locations.first.latitude;
      final lng = locations.first.longitude;
      final dist = Geolocator.distanceBetween(
        widget.userPosition!.latitude, widget.userPosition!.longitude, lat, lng,
      );
      final geo = _MerchantGeoData(address: address, distanceMeters: dist, lat: lat, lng: lng);
      _geoCache[merchantId] = geo;
      return geo;
    } catch (_) {
      return null;
    }
  }

  String _formatDistance(double meters) {
    return meters < 1000
        ? "${meters.toStringAsFixed(0)} m"
        : "${(meters / 1000).toStringAsFixed(1)} km";
  }

  @override
  Widget build(BuildContext context) {
    final Color bgColor = widget.isDarkMode ? const Color(0xFF121212) : const Color(0xFFFDF2F8);

    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'merchant')
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final allMerchants = snapshot.data!.docs;

        return FutureBuilder<List<_MerchantWithGeo>>(
          future: _buildMerchantList(allMerchants),
          builder: (context, geoSnap) {
            final merchants = geoSnap.data ?? [];
            final inRadius = merchants.where((m) =>
              m.geo == null || m.geo!.distanceMeters == null ||
              m.geo!.distanceMeters! <= widget.currentDistance).toList();
            final beyondRadius = merchants.where((m) =>
              m.geo != null && m.geo!.distanceMeters != null &&
              m.geo!.distanceMeters! > widget.currentDistance).toList();

            return Container(
              color: bgColor,
              child: CustomScrollView(
                slivers: [
                  // ── En-tête avec titre et distance ──
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.radar, color: widget.koudPink, size: 26),
                              const SizedBox(width: 8),
                              Text(
                                t("Radar des commerçants", "Merchant Radar"),
                                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: widget.textColor),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            t(
                              "${inRadius.length} commerçant${inRadius.length > 1 ? 's' : ''} dans un rayon de ${(widget.currentDistance / 1000).toStringAsFixed(1)} km",
                              "${inRadius.length} merchant${inRadius.length > 1 ? 's' : ''} within ${(widget.currentDistance / 1000).toStringAsFixed(1)} km",
                            ),
                            style: TextStyle(color: widget.textColor.withOpacity(0.55), fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // ── Carte radar ──
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: _RadarMapWidget(
                        userPosition: widget.userPosition,
                        radiusMeters: widget.currentDistance,
                        merchants: merchants,
                        koudPink: widget.koudPink,
                        koudGreen: widget.koudGreen,
                        isDarkMode: widget.isDarkMode,
                        isEnglish: widget.isEnglish,
                      ),
                    ),
                  ),

                  const SliverToBoxAdapter(child: SizedBox(height: 16)),

                  // ── Titre section commerçants dans le rayon ──
                  if (inRadius.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                        child: Text(
                          t("Dans votre rayon", "Within your range").toUpperCase(),
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey),
                        ),
                      ),
                    ),

                  // ── Liste commerçants dans le rayon ──
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) => _buildMerchantCard(inRadius[index], isInRadius: true),
                      childCount: inRadius.length,
                    ),
                  ),

                  // ── Séparateur et bouton "voir les plus loin" ──
                  if (beyondRadius.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                        child: GestureDetector(
                          onTap: () => setState(() => _showBeyondRadius = !_showBeyondRadius),
                          child: Row(
                            children: [
                              Expanded(
                                child: Divider(color: widget.textColor.withOpacity(0.12)),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                _showBeyondRadius
                                    ? t("Masquer les plus loin (${beyondRadius.length})", "Hide farther ones (${beyondRadius.length})")
                                    : t("Voir aussi les plus loin (${beyondRadius.length})", "Also show farther ones (${beyondRadius.length})"),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: widget.textColor.withOpacity(0.4),
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Icon(
                                _showBeyondRadius ? Icons.expand_less : Icons.expand_more,
                                size: 16,
                                color: widget.textColor.withOpacity(0.35),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Divider(color: widget.textColor.withOpacity(0.12)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // ── Liste commerçants hors rayon (affichés si toggle actif) ──
                  if (_showBeyondRadius)
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _buildMerchantCard(beyondRadius[index], isInRadius: false),
                        childCount: beyondRadius.length,
                      ),
                    ),

                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<List<_MerchantWithGeo>> _buildMerchantList(List<QueryDocumentSnapshot> docs) async {
    final List<_MerchantWithGeo> result = [];
    for (final doc in docs) {
      final data = doc.data() as Map<String, dynamic>;
      final geo = await _getMerchantGeo(doc.id);
      result.add(_MerchantWithGeo(
        id: doc.id,
        name: data['username'] ?? data['email']?.toString().split('@')[0] ?? '?',
        address: geo?.address ?? (data['address']?.toString().trim() ?? ''),
        geo: geo,
      ));
    }
    // Trier par distance croissante
    result.sort((a, b) {
      final da = a.geo?.distanceMeters;
      final db = b.geo?.distanceMeters;
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return da.compareTo(db);
    });
    return result;
  }

  Widget _buildMerchantCard(_MerchantWithGeo m, {required bool isInRadius}) {
    final dist = m.geo?.distanceMeters;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Opacity(
        opacity: isInRadius ? 1.0 : 0.55,
        child: Container(
          decoration: BoxDecoration(
            color: widget.cardColor,
            borderRadius: BorderRadius.circular(16),
            border: widget.isDarkMode
                ? Border.all(color: Colors.white.withOpacity(0.05))
                : (isInRadius
                    ? Border.all(color: widget.koudGreen.withOpacity(0.15))
                    : null),
            boxShadow: widget.isDarkMode
                ? null
                : [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8, offset: const Offset(0, 3))],
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            leading: CircleAvatar(
              backgroundColor: isInRadius
                  ? widget.koudGreen.withOpacity(0.12)
                  : Colors.grey.withOpacity(0.12),
              child: Icon(
                Icons.storefront,
                color: isInRadius ? widget.koudGreen : Colors.grey,
                size: 22,
              ),
            ),
            title: Text(
              m.name,
              style: TextStyle(fontWeight: FontWeight.w600, color: widget.textColor, fontSize: 15),
            ),
            subtitle: m.address.isNotEmpty
                ? Text(m.address, style: TextStyle(color: widget.textColor.withOpacity(0.5), fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis)
                : null,
            trailing: dist != null
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isInRadius
                          ? widget.koudGreen.withOpacity(0.1)
                          : Colors.grey.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _formatDistance(dist),
                      style: TextStyle(
                        color: isInRadius ? widget.koudGreen : Colors.grey,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
//  WIDGET : carte radar dessinée avec Canvas (sans dépendance)
// ─────────────────────────────────────────────────────────────

class _RadarMapWidget extends StatelessWidget {
  final Position? userPosition;
  final double radiusMeters;
  final List<_MerchantWithGeo> merchants;
  final Color koudPink;
  final Color koudGreen;
  final bool isDarkMode;
  final bool isEnglish;

  const _RadarMapWidget({
    required this.userPosition,
    required this.radiusMeters,
    required this.merchants,
    required this.koudPink,
    required this.koudGreen,
    required this.isDarkMode,
    required this.isEnglish,
  });

  String t(String fr, String en) => isEnglish ? en : fr;

  @override
  Widget build(BuildContext context) {
    final Color bg = isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;

    if (userPosition == null) {
      return Container(
        height: 200,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
          boxShadow: isDarkMode ? null : [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10)],
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.location_off, color: Colors.grey.shade400, size: 40),
              const SizedBox(height: 10),
              Text(
                t("Position GPS non disponible", "GPS position unavailable"),
                style: const TextStyle(color: Colors.grey, fontSize: 13),
              ),
            ],
          ),
        ),
      );
    }

    // Filtrer les commerçants avec coordonnées
    final merchantsWithCoords = merchants.where((m) => m.geo?.lat != null && m.geo?.lng != null).toList();

    return Container(
      height: 240,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        boxShadow: isDarkMode ? null : [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, 3))],
      ),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        painter: _RadarPainter(
          userLat: userPosition!.latitude,
          userLng: userPosition!.longitude,
          radiusMeters: radiusMeters,
          merchants: merchantsWithCoords,
          koudPink: koudPink,
          koudGreen: koudGreen,
          isDarkMode: isDarkMode,
        ),
        child: Stack(
          children: [
            // Étiquette distance en bas à droite
            Positioned(
              bottom: 10,
              right: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: (isDarkMode ? Colors.black : Colors.white).withOpacity(0.7),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.radio_button_checked, size: 12, color: koudPink.withOpacity(0.8)),
                    const SizedBox(width: 4),
                    Text(
                      "r = ${(radiusMeters / 1000).toStringAsFixed(1)} km",
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isDarkMode ? Colors.white70 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Légende
            Positioned(
              bottom: 10,
              left: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: (isDarkMode ? Colors.black : Colors.white).withOpacity(0.7),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.my_location, size: 12, color: koudPink),
                    const SizedBox(width: 4),
                    Text(
                      t("Vous", "You"),
                      style: TextStyle(fontSize: 11, color: isDarkMode ? Colors.white70 : Colors.black54),
                    ),
                    const SizedBox(width: 8),
                    Icon(Icons.storefront, size: 12, color: koudGreen),
                    const SizedBox(width: 4),
                    Text(
                      t("Magasin", "Store"),
                      style: TextStyle(fontSize: 11, color: isDarkMode ? Colors.white70 : Colors.black54),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  final double userLat;
  final double userLng;
  final double radiusMeters;
  final List<_MerchantWithGeo> merchants;
  final Color koudPink;
  final Color koudGreen;
  final bool isDarkMode;

  _RadarPainter({
    required this.userLat,
    required this.userLng,
    required this.radiusMeters,
    required this.merchants,
    required this.koudPink,
    required this.koudGreen,
    required this.isDarkMode,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    // Fond de la carte (grille légère)
    final gridPaint = Paint()
      ..color = (isDarkMode ? Colors.white : Colors.grey).withOpacity(0.05)
      ..strokeWidth = 1;
    for (int i = 0; i < size.width; i += 30) {
      canvas.drawLine(Offset(i.toDouble(), 0), Offset(i.toDouble(), size.height), gridPaint);
    }
    for (int j = 0; j < size.height; j += 30) {
      canvas.drawLine(Offset(0, j.toDouble()), Offset(size.width, j.toDouble()), gridPaint);
    }

    // Cercle de rayon estompé
    final radiusPx = size.width * 0.38; // Le rayon sélectionné occupe ~38% de la largeur

    // Remplissage du cercle très transparent
    final fillPaint = Paint()
      ..color = koudPink.withOpacity(0.04)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, radiusPx, fillPaint);

    // Bord du cercle pointillé et léger
    final dashPaint = Paint()
      ..color = koudPink.withOpacity(0.3)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    _drawDashedCircle(canvas, center, radiusPx, dashPaint);

    // Cercle intérieur de référence (moitié du rayon)
    final innerPaint = Paint()
      ..color = (isDarkMode ? Colors.white : Colors.grey).withOpacity(0.07)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, radiusPx * 0.5, innerPaint);

    // Croix centrale subtile
    final crossPaint = Paint()
      ..color = (isDarkMode ? Colors.white : Colors.grey).withOpacity(0.1)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(center.dx, center.dy - radiusPx * 1.1), Offset(center.dx, center.dy + radiusPx * 1.1), crossPaint);
    canvas.drawLine(Offset(center.dx - radiusPx * 1.1, center.dy), Offset(center.dx + radiusPx * 1.1, center.dy), crossPaint);

    // Marqueurs commerçants
    // Calculer l'échelle : radiusPx correspond à radiusMeters
    final double scale = radiusPx / radiusMeters;
    // Conversion deg -> mètres approx (à la latitude de l'utilisateur)
    const double metersPerDegLat = 111320.0;
    final double metersPerDegLng = 111320.0 * math.cos(userLat * math.pi / 180.0);

    for (final m in merchants) {
      if (m.geo?.lat == null || m.geo?.lng == null) continue;
      final dLat = (m.geo!.lat! - userLat) * metersPerDegLat;
      final dLng = (m.geo!.lng! - userLng) * metersPerDegLng;
      // dLat positif = nord (haut), dLng positif = est (droite)
      final dx = dLng * scale;
      final dy = -dLat * scale; // inverser Y (écran)
      final pos = center + Offset(dx, dy);

      // Clamp dans le canvas
      if (pos.dx < 8 || pos.dx > size.width - 8 || pos.dy < 8 || pos.dy > size.height - 8) continue;

      final isInRadius = m.geo!.distanceMeters != null && m.geo!.distanceMeters! <= radiusMeters;
      final dotColor = isInRadius ? koudGreen : Colors.grey;
      final dotOpacity = isInRadius ? 1.0 : 0.45;

      // Halo
      final haloPaint = Paint()
        ..color = dotColor.withOpacity(0.15 * dotOpacity)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(pos, 10, haloPaint);

      // Cercle plein
      final dotPaint = Paint()
        ..color = dotColor.withOpacity(dotOpacity)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(pos, 5, dotPaint);

      // Bord blanc
      final borderDotPaint = Paint()
        ..color = Colors.white.withOpacity(0.8 * dotOpacity)
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke;
      canvas.drawCircle(pos, 5, borderDotPaint);
    }

    // Point utilisateur
    final userHaloPaint = Paint()
      ..color = koudPink.withOpacity(0.2)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 14, userHaloPaint);

    final userOuterPaint = Paint()
      ..color = koudPink.withOpacity(0.4)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 10, userOuterPaint);

    final userDotPaint = Paint()
      ..color = koudPink
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, 6, userDotPaint);

    final userBorderPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(center, 6, userBorderPaint);
  }

  void _drawDashedCircle(Canvas canvas, Offset center, double radius, Paint paint) {
    const int segments = 40;
    const double dashFraction = 0.6;
    for (int i = 0; i < segments; i++) {
      if (i % 2 != 0) continue;
      final startAngle = (i / segments) * 2 * math.pi;
      final sweepAngle = (dashFraction / segments) * 2 * math.pi;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle, sweepAngle, false, paint,
      );
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) =>
      old.radiusMeters != radiusMeters ||
      old.merchants.length != merchants.length ||
      old.userLat != userLat ||
      old.userLng != userLng;
}

// ─────────────────────────────────────────────────────────────
//  Modèles de données pour le Radar
// ─────────────────────────────────────────────────────────────

class _MerchantGeoData {
  final String address;
  final double? distanceMeters;
  final double? lat;
  final double? lng;

  _MerchantGeoData({
    required this.address,
    required this.distanceMeters,
    required this.lat,
    required this.lng,
  });
}

class _MerchantWithGeo {
  final String id;
  final String name;
  final String address;
  final _MerchantGeoData? geo;

  _MerchantWithGeo({
    required this.id,
    required this.name,
    required this.address,
    required this.geo,
  });
}

// --- NOUVEAU DESIGN CENTRE D'AIDE ---
class HelpCenterPage extends StatelessWidget {
  final Color pink; 
  final Color green; 
  final bool isEnglish;
  final bool isDarkMode;

  const HelpCenterPage({super.key, required this.pink, required this.green, required this.isEnglish, required this.isDarkMode});
  
  String t(String fr, String en) => isEnglish ? en : fr;

  @override 
  Widget build(BuildContext context) {
    Color bgColor = isDarkMode ? const Color(0xFF121212) : const Color(0xFFFDF2F8);
    Color cardColor = isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;
    Color textColor = isDarkMode ? Colors.white : const Color(0xFF1A1A1A);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent, elevation: 0, iconTheme: IconThemeData(color: textColor),
        title: Text(t("Centre d'aide", "Help Center"), style: TextStyle(fontWeight: FontWeight.bold, color: textColor)), 
        centerTitle: true
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, 
          children: [
            Text(
              t("Comment pouvons-nous vous aider ?", "How can we help you?"),
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: textColor),
            ),
            const SizedBox(height: 25),
            
            _buildFAQTile(cardColor, textColor, t("Comment réserver une offre ?", "How to book an offer?"), t("Naviguez vers l'onglet Flash, cliquez sur une offre qui vous intéresse pour voir les détails, et appuyez sur 'Réserver'.", "Go to the Flash tab, click on an offer to see details, and tap 'Reserve'."), Icons.shopping_bag_outlined),
            _buildFAQTile(cardColor, textColor, t("Où et comment payer ?", "Where and how to pay?"), t("Le paiement s'effectue directement en boutique lors du retrait de votre commande. Koudpousse ne prend aucune commission.", "Payment is made directly in the shop when you pick up your order. Koudpousse takes zero commission."), Icons.euro_outlined),
            _buildFAQTile(cardColor, textColor, t("Je suis commerçant, comment publier ?", "I'm a merchant, how to post?"), t("Dans votre profil, passez en compte Commerçant. Un formulaire de création apparaîtra dans l'onglet Flash.", "In your profile, switch to Merchant account. A creation form will appear in the Flash tab."), Icons.storefront_outlined),
            
            const SizedBox(height: 40),
            Container(
              padding: const EdgeInsets.all(20), 
              decoration: BoxDecoration(color: pink.withOpacity(0.15), borderRadius: BorderRadius.circular(25)),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: pink.withOpacity(0.3), shape: BoxShape.circle),
                    child: Icon(Icons.support_agent, color: pink, size: 30),
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t("Une autre question ?", "Another question?"), style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: textColor)), 
                        const SizedBox(height: 5),
                        Text(t("Nous répondons sous 24h", "We reply within 24h"), style: TextStyle(fontSize: 13, color: textColor.withOpacity(0.7))), 
                      ]
                    )
                  ),
                ],
              ),
            ),
            const SizedBox(height: 15),
            Center(
              child: SelectableText("koudpousse.contact@gmail.com", style: TextStyle(color: pink, fontWeight: FontWeight.bold, fontSize: 16)),
            )
          ],
        ),
      ),
    );
  }

  Widget _buildFAQTile(Color cardColor, Color textColor, String q, String a, IconData icon) { 
    return Card(
      color: cardColor,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15), side: isDarkMode ? BorderSide(color: Colors.white.withOpacity(0.05)) : BorderSide(color: Colors.grey.withOpacity(0.1))),
      child: Theme(
        data: ThemeData(dividerColor: Colors.transparent),
        child: ExpansionTile(
          iconColor: pink,
          collapsedIconColor: Colors.grey,
          leading: Icon(icon, color: green),
          title: Text(q, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: textColor)), 
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), 
              child: Text(a, style: TextStyle(color: textColor.withOpacity(0.7), height: 1.4))
            )
          ]
        ),
      ),
    ); 
  }
}

class AboutPage extends StatelessWidget {
  final Color pink; 
  final Color green; 
  final bool isEnglish; 
  final bool isDarkMode;
  
  const AboutPage({
    super.key, 
    required this.pink, 
    required this.green, 
    required this.isEnglish, 
    required this.isDarkMode
  });
  
  String t(String fr, String en) => isEnglish ? en : fr;

  @override 
  Widget build(BuildContext context) {
    Color bgColor = isDarkMode ? const Color(0xFF121212) : const Color(0xFFFDF2F8);
    Color cardColor = isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;
    Color textColor = isDarkMode ? Colors.white : const Color(0xFF1A1A1A);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent, 
        elevation: 0, 
        iconTheme: IconThemeData(color: textColor), 
        title: Text(t("À propos", "About"), style: TextStyle(fontWeight: FontWeight.bold, color: textColor)), 
        centerTitle: true
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Image.asset('assets/logo_koudpousse.png', height: 100), 
            const SizedBox(height: 16),
            Text("KOUDPOUSSE", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: pink)),
            Text(t("L'allié de votre commerce de proximité", "Your local business ally"), style: TextStyle(fontStyle: FontStyle.italic, color: textColor.withOpacity(0.7))), 
            const SizedBox(height: 32),
            _buildInfoCard(cardColor, textColor, t("C'est quoi ?", "What is it?"), t("Koudpousse connecte les habitants avec leurs commerçants locaux.", "Koudpousse connects residents with their local merchants."), Icons.lightbulb_outline), 
            const SizedBox(height: 16),
            _buildInfoCard(cardColor, textColor, t("Comment ça marche ?", "How does it work?"), t("Les commerçants publient des offres 'Flash'.", "Merchants post 'Flash' offers."), Icons.settings_input_antenna), 
            const SizedBox(height: 16),
            _buildInfoCard(cardColor, textColor, t("Notre engagement", "Our commitment"), t("Soutenir l'économie locale.", "Supporting the local economy."), Icons.favorite_border), 
            const SizedBox(height: 40),
            const Text("Version 1.0.0", style: TextStyle(color: Colors.grey, fontSize: 12)),
          ]
        ),
      ),
    );
  }

  Widget _buildInfoCard(Color cardColor, Color textColor, String title, String desc, IconData icon) { 
    return Container(
      padding: const EdgeInsets.all(16), 
      decoration: BoxDecoration(
        color: cardColor, 
        borderRadius: BorderRadius.circular(20), 
        border: isDarkMode ? Border.all(color: Colors.white.withOpacity(0.05)) : null, 
        boxShadow: isDarkMode ? null : [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, 4))]
      ), 
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start, 
        children: [
          Icon(icon, color: green), 
          const SizedBox(width: 16), 
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, 
              children: [
                Text(title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: textColor)), 
                const SizedBox(height: 4), 
                Text(desc, style: TextStyle(color: textColor.withOpacity(0.7), fontSize: 14))
              ]
            )
          )
        ]
      )
    ); 
  }
}