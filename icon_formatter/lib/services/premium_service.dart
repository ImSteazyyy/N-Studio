import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

import '../app/storage.dart';
import 'platform_service.dart';

/// Features gated behind N-Studio Pro.
enum ProFeature {
  nipProjects,
  widgetStudio,
  shapeStudio,
  smartDock,
  qrShare,
  baseCalibration,
  extraPresets,
  wallpaperPro,
}

/// Product ID configured in Google Play Console (Monetize > Products > In-app products).
const String kProProductId = 'nstudio_pro';

/// Manages the N-Studio Pro entitlement and Google Play Billing integration.
class PremiumService extends ChangeNotifier {
  PremiumService._();

  static final PremiumService I = PremiumService._();

  bool _pro = false;
  bool _isGithubBuild = true;
  bool _isProUnlockedByDefault = true;
  bool _isBetaBuild = const bool.fromEnvironment('BETA_BUILD');
  bool _busy = false;
  String? _statusMessage;
  String? _productPrice;
  ProductDetails? _cachedProduct;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSub;
  Completer<bool>? _pendingPurchase;

  /// Test-only override so existing non-paywall widget tests stay unaffected
  /// unless they explicitly test Pro gating.
  @visibleForTesting
  static bool testUnlock = false;

  bool get isGithubBuild => _isGithubBuild;
  bool get isProUnlockedByDefault => _isProUnlockedByDefault;
  bool get isBetaBuild => _isBetaBuild;
  bool get isPro => _pro || _isProUnlockedByDefault || testUnlock;
  bool get busy => _busy;
  String? get statusMessage => _statusMessage;
  String? get productPrice => _productPrice;

  File? _stateFile() {
    try {
      return File('${AppPaths.I.root.path}/premium.json');
    } catch (_) {
      return null;
    }
  }

  /// Loads persisted entitlement from disk and attaches Google Play Billing
  /// listener on Android.
  Future<void> load() async {
    final fl = await PlatformService.buildFlavor();
    _isGithubBuild = fl['isGithubEdition'] == true || fl['isGithubBuild'] == true;
    _isProUnlockedByDefault = fl['isProUnlockedByDefault'] == true || _isGithubBuild;
    _isBetaBuild = fl['isBetaBuild'] == true || const bool.fromEnvironment('BETA_BUILD');
    final f = _stateFile();
    if (f != null) {
      try {
        if (await f.exists()) {
          final data = jsonDecode(await f.readAsString());
          if (data is Map && data['pro'] == true) {
            _pro = true;
            notifyListeners();
          }
        }
      } catch (_) {}
    }
    if (Platform.isAndroid && _purchaseSub == null) {
      try {
        _purchaseSub = InAppPurchase.instance.purchaseStream.listen(
          _onPurchaseUpdated,
          onError: (Object _) {
            _pendingPurchase?.complete(false);
            _pendingPurchase = null;
          },
        );
        unawaited(_refreshProductDetails());
      } catch (_) {}
    }
  }

  Future<void> _refreshProductDetails() async {
    if (!Platform.isAndroid) return;
    try {
      if (!await InAppPurchase.instance.isAvailable()) return;
      final resp = await InAppPurchase.instance.queryProductDetails({
        kProProductId,
      });
      if (resp.productDetails.isNotEmpty) {
        _cachedProduct = resp.productDetails.first;
        _productPrice = _cachedProduct!.price;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _onPurchaseUpdated(List<PurchaseDetails> purchases) async {
    for (final p in purchases) {
      if (p.productID != kProProductId) continue;
      switch (p.status) {
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          if (p.pendingCompletePurchase) {
            try {
              await InAppPurchase.instance.completePurchase(p);
            } catch (_) {}
          }
          await setPro(true);
          _pendingPurchase?.complete(true);
          _pendingPurchase = null;
        case PurchaseStatus.error:
          _statusMessage = p.error?.message ?? 'error';
          _pendingPurchase?.complete(false);
          _pendingPurchase = null;
          notifyListeners();
        case PurchaseStatus.canceled:
          _statusMessage = 'canceled';
          _pendingPurchase?.complete(false);
          _pendingPurchase = null;
          notifyListeners();
        case PurchaseStatus.pending:
          _statusMessage = 'pending';
          notifyListeners();
      }
    }
  }

  Future<void> _save() async {
    final f = _stateFile();
    if (f == null) return;
    try {
      await f.writeAsString(jsonEncode({'pro': _pro}));
    } catch (_) {}
  }

  /// Grants or revokes Pro locally (used by Play Billing callback or dev toggle).
  Future<void> setPro(bool value, {String? message}) async {
    _pro = value;
    _statusMessage = message;
    notifyListeners();
    await _save();
  }

  /// Starts the Google Play Store purchase flow (or unlocks in debug/dev mode).
  Future<bool> purchase({bool devBypass = false}) async {
    if (_busy) return isPro;
    _busy = true;
    _statusMessage = null;
    notifyListeners();
    try {
      if (devBypass || kDebugMode) {
        await setPro(true);
        return true;
      }
      if (!Platform.isAndroid) {
        _statusMessage = 'play_pending';
        return false;
      }
      final available = await InAppPurchase.instance.isAvailable();
      if (!available) {
        _statusMessage = 'play_pending';
        return false;
      }
      if (_cachedProduct == null) {
        await _refreshProductDetails();
      }
      final product = _cachedProduct;
      if (product == null) {
        _statusMessage = 'play_pending';
        return false;
      }
      final c = Completer<bool>();
      _pendingPurchase = c;
      final launched = await InAppPurchase.instance.buyNonConsumable(
        purchaseParam: PurchaseParam(productDetails: product),
      );
      if (!launched) {
        _pendingPurchase = null;
        _statusMessage = 'play_pending';
        return false;
      }
      return await c.future.timeout(
        const Duration(minutes: 3),
        onTimeout: () {
          _pendingPurchase = null;
          return isPro;
        },
      );
    } catch (_) {
      _statusMessage = 'play_pending';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Queries Google Play for previous purchases.
  Future<bool> restore() async {
    if (_busy) return isPro;
    _busy = true;
    _statusMessage = null;
    notifyListeners();
    try {
      await load();
      if (Platform.isAndroid && !isPro) {
        try {
          if (await InAppPurchase.instance.isAvailable()) {
            await InAppPurchase.instance.restorePurchases();
            await Future<void>.delayed(const Duration(milliseconds: 900));
          }
        } catch (_) {}
      }
      if (!_pro) {
        _statusMessage = 'none';
      }
      return isPro;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}
