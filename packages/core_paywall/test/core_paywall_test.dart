import 'package:core_paywall/core_paywall.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final subPlan = const PaywallPlan(
    id: 'pro_annual',
    billingType: PlanBillingType.autoRenewable,
    title: 'Annual Pro',
    localizedPrice: '\$29.99/yr',
    trialDays: 3,
    badgeText: 'SAVE 50%',
  );

  final lifetimePlan = const PaywallPlan(
    id: 'pro_lifetime',
    billingType: PlanBillingType.lifetime,
    title: 'Lifetime',
    localizedPrice: '\$69.99',
    specificPerks: ['Lifetime updates'],
  );

  final consumablePlan = const PaywallPlan(
    id: 'credits_500',
    billingType: PlanBillingType.consumable,
    title: '500 Credits',
    localizedPrice: '\$4.99',
  );

  group('PaywallTemplate & Controller Tests', () {
    test('PaywallTemplate.fromString parses case-insensitively and falls back', () {
      expect(PaywallTemplate.fromString('timeline'), PaywallTemplate.timeline);
      expect(
        PaywallTemplate.fromString('SinglePurchase'),
        PaywallTemplate.singlePurchase,
      );
      expect(PaywallTemplate.fromString('unknown'), PaywallTemplate.classic);
    });

    test('Controller updates CTA, disclaimer and restore visibility per SKU', () {
      final ctrl = PaywallController(
        placement: 'home',
        template: PaywallTemplate.classic,
        plans: [subPlan, lifetimePlan, consumablePlan],
        strings: PaywallStrings.en(),
        onPurchase: (_) async => const PaywallPurchaseResult.success(),
        onRestore: () async => const PaywallPurchaseResult.success(),
      );

      expect(ctrl.selectedPlan?.id, 'pro_annual');
      expect(ctrl.resolvedCtaText, 'Start 3-Day Free Trial');
      expect(ctrl.resolvedLegalDisclaimer, contains('Free for 3 days'));
      expect(ctrl.shouldShowRestore, isTrue);

      ctrl.selectPlan(lifetimePlan);
      expect(ctrl.resolvedCtaText, 'Unlock Forever · \$69.99');
      expect(ctrl.resolvedLegalDisclaimer, contains('Permanent access'));
      expect(ctrl.shouldShowRestore, isTrue);

      ctrl.selectPlan(consumablePlan);
      expect(ctrl.resolvedCtaText, 'Buy Now · \$4.99');
      expect(ctrl.resolvedLegalDisclaimer, contains('consumable purchase'));
      expect(ctrl.shouldShowRestore, isTrue);

      final noRestoreCtrl = PaywallController(
        placement: 'credits',
        template: PaywallTemplate.consumable,
        plans: [consumablePlan],
        strings: PaywallStrings.en(),
        onPurchase: (_) async => const PaywallPurchaseResult.success(),
      );
      expect(noRestoreCtrl.shouldShowRestore, isFalse);
    });

    test('onBeforePurchase hook can cancel purchase flow cleanly', () async {
      bool purchaseCalled = false;
      final ctrl = PaywallController(
        placement: 'export',
        template: PaywallTemplate.classic,
        plans: [subPlan],
        strings: PaywallStrings.en(),
        onBeforePurchase: (_) async => false,
        onPurchase: (_) async {
          purchaseCalled = true;
          return const PaywallPurchaseResult.success();
        },
      );

      final res = await ctrl.purchase();
      expect(res, isNull);
      expect(purchaseCalled, isFalse);
      expect(ctrl.isBusy, isFalse);
    });
  });

  group('Paywall Widget & Flow Tests', () {
    testWidgets('Classic fullscreen paywall handles retention and purchase', (tester) async {
      final events = <PaywallEventType>[];
      PaywallResult? finalResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  finalResult = await Paywall.start(
                    context,
                    placement: 'onboarding',
                    plans: [subPlan, lifetimePlan],
                    links: PaywallLinks(
                      termsUrl: 'https://example.com/terms',
                      privacyUrl: 'https://example.com/privacy',
                      onOpenUrl: (_) {},
                    ),
                    retentionConfig: RetentionConfig(
                      title: 'Wait!',
                      subtitle: 'Try our discounted plan.',
                      offerPlan: lifetimePlan,
                      dismissButtonText: 'Leave',
                    ),
                    onEvent: (e) => events.add(e.type),
                    onPurchase: (plan) async => const PaywallPurchaseResult.success(),
                    onRestore: () async => const PaywallPurchaseResult.success(),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Unlock Pro Access'), findsOneWidget);
      expect(find.text('Start 3-Day Free Trial'), findsOneWidget);
      expect(find.text('Restore'), findsOneWidget);
      expect(events, contains(PaywallEventType.paywallShown));

      // Tap close -> triggers retention dialog once
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Wait!'), findsOneWidget);

      // Dismiss retention dialog -> closes paywall
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      expect(finalResult?.isDismissed, isTrue);
      expect(events, contains(PaywallEventType.retentionShown));
      expect(events, contains(PaywallEventType.paywallDismissed));
    });

    testWidgets('SinglePurchase bottom sheet supports custom contentBuilder', (tester) async {
      PaywallResult? finalResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  finalResult = await Paywall.show(
                    context,
                    placement: '4k_export',
                    template: PaywallTemplate.singlePurchase,
                    plans: [
                      const PaywallPlan(
                        id: 'export_4k',
                        billingType: PlanBillingType.consumable,
                        title: '4K Export',
                        localizedPrice: '\$1.99',
                        description: 'Single high-res export',
                      ),
                    ],
                    links: PaywallLinks(
                      onOpenTerms: () {},
                      onOpenPrivacy: () {},
                    ),
                    contentBuilder: (_) => const Text('Custom Preview Banner'),
                    onPurchase: (_) async => const PaywallPurchaseResult.success(),
                  );
                },
                child: const Text('Unlock'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Unlock'));
      await tester.pumpAndSettle();

      expect(find.text('4K Export'), findsOneWidget);
      expect(find.text('Custom Preview Banner'), findsOneWidget);
      expect(find.text('Restore'), findsNothing);

      await tester.tap(find.text('Buy Now · \$1.99'));
      await tester.pumpAndSettle();

      expect(finalResult?.isPurchased, isTrue);
      expect(finalResult?.plan?.id, 'export_4k');
    });

    testWidgets('PaywallLegalFooter uses default and custom theme styles', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PaywallLegalFooter(
              disclaimer: 'Auto renews',
              strings: PaywallStrings.en(),
              links: PaywallLinks(
                termsUrl: 'https://example.com/terms',
                privacyUrl: 'https://example.com/privacy',
                onOpenUrl: (_) {},
              ),
              showRestore: true,
              onRestore: () {},
              theme: const PaywallTheme(
                footerLinkStyle: TextStyle(
                  fontSize: 14,
                  decoration: TextDecoration.none,
                  color: Colors.teal,
                ),
                disclaimerStyle: TextStyle(
                  fontSize: 13,
                  color: Colors.orange,
                ),
              ),
            ),
          ),
        ),
      );

      final restoreText = tester.widget<Text>(find.text('Restore'));
      expect(restoreText.style?.fontSize, 14);
      expect(restoreText.style?.decoration, TextDecoration.none);
      expect(restoreText.style?.color, Colors.teal);

      final disclaimerText = tester.widget<Text>(find.text('Auto renews'));
      expect(disclaimerText.style?.fontSize, 13);
      expect(disclaimerText.style?.color, Colors.orange);
    });

    testWidgets(
      'Classic paywall shows conditional trial timeline only for trial plans and hides for non-trial',
      (tester) async {
        const monthlyNoTrial = PaywallPlan(
          id: 'pro_monthly',
          billingType: PlanBillingType.autoRenewable,
          title: 'Monthly Pro',
          localizedPrice: '\$12.99/mo',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    Paywall.start(
                      context,
                      placement: 'preview',
                      template: PaywallTemplate.classic,
                      plans: [subPlan, monthlyNoTrial, lifetimePlan],
                      features: const [
                        PaywallFeature(text: 'Custom Business Logo'),
                      ],
                      strings: PaywallStrings.en(
                        title: 'Send Branded PDFs',
                        trustNote: 'Cancel anytime · Local data never locked',
                      ),
                      links: PaywallLinks(
                        termsUrl: 'https://example.com/terms',
                        privacyUrl: 'https://example.com/privacy',
                        onOpenUrl: (_) {},
                      ),
                      onPurchase: (_) async =>
                          const PaywallPurchaseResult.success(),
                      onRestore: () async =>
                          const PaywallPurchaseResult.success(),
                    );
                  },
                  child: const Text('Launch'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Launch'));
        await tester.pumpAndSettle();

        // Trial plan selected initially -> shows both features and trial timeline
        expect(find.text('Custom Business Logo'), findsOneWidget);
        expect(find.text('Today: Instant Full Access'), findsOneWidget);
        expect(
          find.text('Cancel anytime · Local data never locked'),
          findsOneWidget,
        );
        expect(find.text('Terms of Use'), findsOneWidget);
        expect(find.text('Privacy Policy'), findsOneWidget);

        // Switch to non-trial Monthly -> timeline hides & disclaimer includes price
        await tester.ensureVisible(find.text('Monthly Pro'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Monthly Pro'));
        await tester.pumpAndSettle();
        expect(find.text('Today: Instant Full Access'), findsNothing);
        expect(find.textContaining('Billed \$12.99/mo'), findsOneWidget);

        // Switch to Lifetime -> timeline stays hidden
        await tester.ensureVisible(find.text('Lifetime'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lifetime'));
        await tester.pumpAndSettle();
        expect(find.text('Today: Instant Full Access'), findsNothing);
        expect(find.textContaining('Permanent access'), findsOneWidget);
      },
    );
  });
}
