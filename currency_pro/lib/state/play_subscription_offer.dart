import 'package:in_app_purchase_android/billing_client_wrappers.dart';

/// Picks the Play offer that should be sent to [launchBillingFlow].
///
/// Prefers the auto-renewing base plan (`offerId == null` + infinite
/// recurrence). Introductory / prepaid offers are only used when no base
/// plan token exists.
class PlaySubscriptionOffer {
  static SubscriptionOfferDetailsWrapper? pick(
    List<SubscriptionOfferDetailsWrapper>? offers,
  ) {
    if (offers == null || offers.isEmpty) return null;
    SubscriptionOfferDetailsWrapper? base;
    SubscriptionOfferDetailsWrapper? anyToken;
    for (final SubscriptionOfferDetailsWrapper offer in offers) {
      if (offer.offerIdToken.isEmpty) continue;
      anyToken ??= offer;
      if (offer.offerId != null) continue;
      final bool infinite = offer.pricingPhases.any(
        (PricingPhaseWrapper phase) =>
            phase.recurrenceMode == RecurrenceMode.infiniteRecurring,
      );
      if (infinite) return offer;
      base ??= offer;
    }
    return base ?? anyToken ?? offers.first;
  }
}
