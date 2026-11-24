import 'package:currency_pro/state/play_subscription_offer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';

SubscriptionOfferDetailsWrapper _offer({
  required String token,
  String? offerId,
  RecurrenceMode mode = RecurrenceMode.infiniteRecurring,
}) {
  return SubscriptionOfferDetailsWrapper(
    basePlanId: 'premium',
    offerId: offerId,
    offerTags: const <String>[],
    offerIdToken: token,
    pricingPhases: <PricingPhaseWrapper>[
      PricingPhaseWrapper(
        billingCycleCount: mode == RecurrenceMode.finiteRecurring ? 1 : 0,
        billingPeriod: 'P1M',
        formattedPrice: r'$0.99',
        priceAmountMicros: 990000,
        priceCurrencyCode: 'USD',
        recurrenceMode: mode,
      ),
    ],
  );
}

void main() {
  test('picks the auto-renewing base plan over an intro offer', () {
    final SubscriptionOfferDetailsWrapper? picked = PlaySubscriptionOffer.pick(
      <SubscriptionOfferDetailsWrapper>[
        _offer(token: 'intro', offerId: 'trial'),
        _offer(token: 'base'),
      ],
    );
    expect(picked?.offerIdToken, 'base');
  });

  test('falls back to any token when no infinite base plan exists', () {
    final SubscriptionOfferDetailsWrapper? picked = PlaySubscriptionOffer.pick(
      <SubscriptionOfferDetailsWrapper>[
        _offer(
          token: 'prepaid',
          mode: RecurrenceMode.nonRecurring,
        ),
      ],
    );
    expect(picked?.offerIdToken, 'prepaid');
  });

  test('returns null when Play sent no offers', () {
    expect(PlaySubscriptionOffer.pick(null), isNull);
    expect(
      PlaySubscriptionOffer.pick(const <SubscriptionOfferDetailsWrapper>[]),
      isNull,
    );
  });
}
