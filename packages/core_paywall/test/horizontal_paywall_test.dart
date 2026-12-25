import 'package:core_paywall/core_paywall.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final testPlans = <PaywallPlan>[
    const PaywallPlan(
      id: 'monthly',
      billingType: PlanBillingType.autoRenewable,
      title: 'Pro Monthly',
      localizedPrice: r'$14.99 / mo',
      specificPerks: ['200 AI runs/mo', 'Full lossless export'],
    ),
    const PaywallPlan(
      id: 'yearly',
      billingType: PlanBillingType.autoRenewable,
      title: 'Pro Yearly',
      localizedPrice: r'$79 / yr',
      originalPrice: r'$179.88',
      badgeText: 'SAVE 56%',
      pricePerUnitText: r'$6.58 / mo',
      specificPerks: ['2,400 AI runs/yr', 'All 3 studios included'],
    ),
    const PaywallPlan(
      id: 'byok',
      billingType: PlanBillingType.lifetime,
      title: 'Studio BYOK',
      localizedPrice: r'$149 once',
      badgeText: 'BYOK READY',
      specificPerks: ['Bring your own key', 'Zero monthly fees'],
    ),
  ];

  testWidgets('Paywall.showDialog renders 3 horizontal columns on desktop and triggers purchase', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    String? boughtId;
    PaywallResult? result;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await Paywall.showDialog(
                    ctx,
                    placement: 'test_desktop',
                    plans: testPlans,
                    initialSelectedPlanId: 'yearly',
                    links: const PaywallLinks(),
                    features: const [
                      PaywallFeature(icon: Icons.shield, text: '100% Local Privacy'),
                    ],
                    onPurchase: (plan) async {
                      boughtId = plan.id;
                      return const PaywallPurchaseResult.success();
                    },
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Pro Monthly'), findsOneWidget);
    expect(find.text('Pro Yearly'), findsOneWidget);
    expect(find.text('Studio BYOK'), findsOneWidget);
    expect(find.text('100% Local Privacy'), findsOneWidget);

    // Verify all 3 cards sit side-by-side horizontally (same Y top, increasing X)
    final monthlyPos = tester.getTopLeft(find.text('Pro Monthly'));
    final yearlyPos = tester.getTopLeft(find.text('Pro Yearly'));
    final byokPos = tester.getTopLeft(find.text('Studio BYOK'));
    expect(yearlyPos.dx, greaterThan(monthlyPos.dx));
    expect(byokPos.dx, greaterThan(yearlyPos.dx));
    expect((monthlyPos.dy - yearlyPos.dy).abs(), lessThan(4));

    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(boughtId, 'yearly');
    expect(result?.outcome, PaywallOutcome.purchased);
  });

  testWidgets('HorizontalPaywallView stacks cleanly on narrow 400x800 viewport & triggers retention', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    PaywallResult? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await Paywall.showDialog(
                    ctx,
                    placement: 'test_narrow',
                    plans: testPlans,
                    initialSelectedPlanId: 'yearly',
                    links: const PaywallLinks(),
                    retentionConfig: const RetentionConfig(
                      title: 'Wait!',
                      subtitle: 'Try 3 pages free',
                      offerPlan: PaywallPlan(
                        id: 'free_sample',
                        billingType: PlanBillingType.consumable,
                        title: 'Free Sample',
                        localizedPrice: r'$0',
                      ),
                      acceptButtonText: 'Claim Free Sample',
                    ),
                    onPurchase: (plan) async => const PaywallPurchaseResult.success(),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Wait!'), findsOneWidget);
    await tester.tap(find.text('Claim Free Sample'));
    await tester.pumpAndSettle();

    expect(result?.outcome, PaywallOutcome.purchased);
  });
}
