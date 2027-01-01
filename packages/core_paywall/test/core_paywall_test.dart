import 'dart:async';

import 'package:core_paywall/core_paywall.dart';
import 'package:core_paywall/src/utils/paywall_error_localizer.dart';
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

    test('dispose mid-purchase skips onPurchase and does not throw on notifyListeners',
        () async {
      final beforeCompleter = Completer<bool>();
      var purchaseCalled = false;
      final ctrl = PaywallController(
        placement: 'home',
        template: PaywallTemplate.classic,
        plans: [subPlan],
        strings: PaywallStrings.en(),
        onBeforePurchase: (_) => beforeCompleter.future,
        onPurchase: (_) async {
          purchaseCalled = true;
          return const PaywallPurchaseResult.success();
        },
      );

      final purchaseFuture = ctrl.purchase();
      ctrl.dispose();
      beforeCompleter.complete(true);

      final res = await purchaseFuture;
      expect(res, isNull);
      expect(purchaseCalled, isFalse);
    });

    test('throwing onEvent callback does not deadlock isBusy', () async {
      final ctrl = PaywallController(
        placement: 'home',
        template: PaywallTemplate.classic,
        plans: [subPlan],
        strings: PaywallStrings.en(),
        onEvent: (_) => throw StateError('analytics crashed'),
        onPurchase: (_) async => const PaywallPurchaseResult.success(),
      );

      final res = await ctrl.purchase();
      expect(res?.isPurchased, isTrue);
      expect(ctrl.isBusy, isFalse);
      ctrl.dispose();
    });

    test('English trial disclaimer discloses auto-renewal and async load error uses load fallback',
        () async {
      final en = PaywallStrings.en();
      expect(en.trialDisclaimerTemplate.toLowerCase(), contains('automatically renews'));

      final completer = Completer<List<PaywallPlan>>();
      final ctrl = PaywallController(
        placement: 'home',
        template: PaywallTemplate.classic,
        plans: completer.future,
        strings: en,
        onPurchase: (_) async => const PaywallPurchaseResult.success(),
      );
      expect(ctrl.isLoadingPlans, isTrue);

      completer.completeError(Exception('boom'));
      await Future<void>.delayed(Duration.zero);

      expect(ctrl.isLoadingPlans, isFalse);
      expect(ctrl.isLoadError, isTrue);
      expect(
        PaywallErrorLocalizer.localize(
          ctrl.errorMessage!,
          isLoadError: ctrl.isLoadError,
        ),
        contains('Failed to load plans'),
      );
      ctrl.dispose();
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

    testWidgets(
      'Timeline, Comparison, Consumable, and SinglePurchase render cleanly at 320px and handle empty/single SKU',
      (tester) async {
        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // 1. Timeline with empty plans shows emptyPlansText (not broken trial timeline)
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => Paywall.start(
                  ctx,
                  placement: 'tl_empty',
                  template: PaywallTemplate.timeline,
                  plans: const [],
                  links: const PaywallLinks(),
                  onPurchase: (_) async => const PaywallPurchaseResult.success(),
                ),
                child: const Text('OpenTL'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('OpenTL'));
        await tester.pumpAndSettle();
        expect(find.text('No plans available right now.'), findsOneWidget);
        expect(find.text('Today: Instant Full Access'), findsNothing);
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();

        // 2. Consumable grid at 320px width renders without overflow
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => Paywall.show(
                  ctx,
                  placement: 'cons_320',
                  template: PaywallTemplate.consumable,
                  plans: [
                    const PaywallPlan(
                      id: 'p1',
                      billingType: PlanBillingType.consumable,
                      title: '100 Credits',
                      description: 'Starter pack',
                      localizedPrice: '\$1.99',
                      badgeText: 'HOT',
                    ),
                    const PaywallPlan(
                      id: 'p2',
                      billingType: PlanBillingType.consumable,
                      title: '500 Credits',
                      description: 'Best value',
                      localizedPrice: '\$6.99',
                      badgeText: 'BEST',
                    ),
                  ],
                  links: const PaywallLinks(),
                  onPurchase: (_) async => const PaywallPurchaseResult.success(),
                ),
                child: const Text('OpenCons'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('OpenCons'));
        await tester.pumpAndSettle();
        expect(find.text('100 Credits'), findsOneWidget);
        expect(find.text('500 Credits'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();

        // 3. SinglePurchase with full-width heroBuilder and custom ctaText still displays price
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => Paywall.show(
                  ctx,
                  placement: 'single_hero',
                  template: PaywallTemplate.singlePurchase,
                  plans: [
                    const PaywallPlan(
                      id: 'exp',
                      billingType: PlanBillingType.consumable,
                      title: 'HD Export',
                      localizedPrice: '\$2.99',
                      ctaText: 'Unlock Export',
                    ),
                  ],
                  heroBuilder: (_) => const SizedBox(
                    width: double.infinity,
                    height: 40,
                    child: ColoredBox(color: Colors.blue),
                  ),
                  links: const PaywallLinks(),
                  onPurchase: (_) async => const PaywallPurchaseResult.success(),
                ),
                child: const Text('OpenSingle'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('OpenSingle'));
        await tester.pumpAndSettle();
        expect(find.text('\$2.99'), findsOneWidget);
        expect(find.text('Unlock Export'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Comparison paywall shows plan cards above table, pins compact note + CTA, and keeps card Y stable on switch',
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
                      placement: 'cmp_layout',
                      template: PaywallTemplate.comparison,
                      plans: [subPlan, monthlyNoTrial],
                      features: const [
                        PaywallFeature(
                          text: 'Unlimited Docs',
                          includedInFree: true,
                        ),
                        PaywallFeature(text: 'Custom Logo'),
                      ],
                      strings: PaywallStrings.en(
                        title: 'Upgrade to Pro',
                        trustNote: 'Cancel anytime',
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
                  child: const Text('OpenCmp'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('OpenCmp'));
        await tester.pumpAndSettle();

        final annualTopBefore = tester.getTopLeft(find.text('Annual Pro')).dy;
        final monthlyTopBefore =
            tester.getTopLeft(find.text('Monthly Pro')).dy;
        final tableTop = tester.getTopLeft(find.text('Custom Logo')).dy;

        // Plan cards appear ABOVE the comparison table
        expect(annualTopBefore, lessThan(tableTop));
        expect(monthlyTopBefore, lessThan(tableTop));

        // Compact 1-line billing note updates without shifting plan cards
        expect(
          find.text('3 days free, then \$29.99/yr · Cancel anytime'),
          findsOneWidget,
        );
        await tester.tap(find.text('Monthly Pro'));
        await tester.pumpAndSettle();
        expect(
          find.text('Billed \$12.99/mo · Cancel anytime'),
          findsOneWidget,
        );
        expect(tester.getTopLeft(find.text('Annual Pro')).dy, annualTopBefore);
        expect(
          tester.getTopLeft(find.text('Monthly Pro')).dy,
          monthlyTopBefore,
        );
      },
    );

    testWidgets(
      'Paywall.custom composes bodyBuilder inside PaywallScaffold and completes purchase',
      (tester) async {
        PaywallResult? result;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    result = await Paywall.custom(
                      context,
                      placement: 'custom_flow',
                      plans: [subPlan, lifetimePlan],
                      links: PaywallLinks(
                        termsUrl: 'https://example.com/terms',
                        privacyUrl: 'https://example.com/privacy',
                        onOpenUrl: (_) {},
                      ),
                      onPurchase: (_) async =>
                          const PaywallPurchaseResult.success(),
                      onRestore: () async =>
                          const PaywallPurchaseResult.success(),
                      bodyBuilder: (ctx, ctrl, onRestore) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 56),
                          const Text('Custom Contractor Hero'),
                          const SizedBox(height: 12),
                          PaywallPlanList(
                            controller: ctrl,
                            theme: const PaywallTheme(),
                          ),
                        ],
                      ),
                    );
                  },
                  child: const Text('OpenCustom'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('OpenCustom'));
        await tester.pumpAndSettle();

        expect(find.text('Custom Contractor Hero'), findsOneWidget);
        expect(find.text('Annual Pro'), findsOneWidget);
        expect(find.text('Start 3-Day Free Trial'), findsOneWidget);

        await tester.tap(find.text('Start 3-Day Free Trial'));
        await tester.pumpAndSettle();

        expect(result?.isPurchased, isTrue);
        expect(result?.plan?.id, 'pro_annual');
      },
    );

    test('PaywallProductCache deduplicates inflight fetches and hydrates persistent cache',
        () async {
      String? persistedRaw;
      int persistedAtMs = 0;
      int fetchCount = 0;
      final completer = Completer<List<String>>();

      final cache = PaywallProductCache<String>(
        fetcher: () {
          fetchCount++;
          return completer.future;
        },
        toJson: (s) => {'v': s},
        fromJson: (m) => m['v'] as String,
        readRaw: () => persistedRaw,
        writeRaw: (raw) => persistedRaw = raw,
        readUpdatedAtMs: () => persistedAtMs,
        writeUpdatedAtMs: (ms) => persistedAtMs = ms,
      );

      // Concurrent preloads share one network call
      final f1 = cache.preload();
      final f2 = cache.preload();
      expect(fetchCount, 1);
      completer.complete(['pro_annual', 'pro_monthly']);
      expect(await f1, ['pro_annual', 'pro_monthly']);
      expect(await f2, ['pro_annual', 'pro_monthly']);
      expect(cache.isFresh, isTrue);

      // Fresh memory hit avoids refetch
      await cache.preload();
      expect(fetchCount, 1);

      // Cold restart hydrates synchronously from persisted JSON
      cache.clearMemory();
      expect(cache.getCachedSync(), ['pro_annual', 'pro_monthly']);
    });

    test('compactBillingNote follows PaywallStrings.zh() and retentionConfigBuilder resolves lazily',
        () {
      RetentionConfig? dynamicRetention;
      final ctrl = PaywallController(
        placement: 'zh_test',
        template: PaywallTemplate.comparison,
        plans: [subPlan],
        strings: PaywallStrings.zh(),
        retentionConfigBuilder: () => dynamicRetention,
        onPurchase: (_) async => const PaywallPurchaseResult.success(),
      );

      expect(ctrl.resolvedCompactBillingNote, contains('天免费试用'));
      expect(ctrl.canTriggerRetention, isFalse);

      // Products finish loading -> lazy builder now supplies Lifetime retention
      dynamicRetention = RetentionConfig(
        title: '等等',
        subtitle: '终身买断',
        offerPlan: lifetimePlan,
      );
      expect(ctrl.canTriggerRetention, isTrue);
      expect(ctrl.resolvedRetentionConfig?.offerPlan?.id, lifetimePlan.id);
      ctrl.dispose();
    });
  });
}
