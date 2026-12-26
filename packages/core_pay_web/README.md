# core_pay_web

Web 端支付实现底座，基于 `core_pay_base` 抽象契约与 `dart:js_interop`，同时支持 **Creem** 与 **Paddle Billing v2** 顶层弹窗收银台，二者独立共存、互不干扰，并预留 `api_hub` Cloudflare Worker 下单钩子与 Webhook 权益确认机制。

## 🏷️ 最新版本 Tag 与支持平台

- **最新 Tag**：`pay_web@1.0.1`
- **支持平台**：`Web`（`iOS / Android / macOS / Windows` 与纯 Dart 单测可安全编译并通过条件导出 stub 兜底，但仅在浏览器中调起支付弹窗）

## 📦 接入方式 (Installation)

> 说明：`core_pay_web` 已全量透传 `core_pay_base`，业务 App 只需依赖本包，无需再直连 `core_pay_base`。

```yaml
dependencies:
  core_pay_web:
    git:
      url: git@github.com:janzun/flutter_foundation.git
      path: packages/core_pay_web
      ref: pay_web@1.0.1
```

## ⚙️ 必要配置 (Configuration)

### 1. 在 `web/index.html` 注入 Paddle SDK 与统一桥接脚本

将下方 `core_pay_bridge.js` 保存到 `web/core_pay_bridge.js`（该脚本 **无 Flutter 依赖，可直接复用于纯 HTML/JS 网页**），并在 `web/index.html` 的 `<head>` 中引入：

```html
<!-- Paddle Billing v2 官方 JS SDK -->
<script src="https://cdn.paddle.com/paddle/v2/paddle.js" defer></script>
<!-- Creem / Paddle 统一顶层弹窗桥接（Flutter Web 与纯 Web 可直接共用） -->
<script src="core_pay_bridge.js" defer></script>
```

### 2. `web/core_pay_bridge.js` 完整实现

```js
(function () {
  if (window.CorePayWebBridge) return;

  const CREEM_MODAL_ID = '__core_pay_creem_overlay__';
  let creemConfig = { testMode: false, theme: 'light', successUrl: null };
  let creemState = null; // { resolve, messageHandler, settled, container }

  let paddleInitialized = false;
  let paddleConfig = { clientToken: null, sandbox: false, theme: 'light', locale: null, variant: null };
  let paddleState = null; // { resolve, settled }

  function settleState(state, result) {
    if (!state || state.settled) return;
    state.settled = true;
    if (state.cleanup) state.cleanup();
    state.resolve(result);
  }

  function removeCreemOverlay() {
    const existing = document.getElementById(CREEM_MODAL_ID);
    if (existing && existing.parentNode) {
      existing.parentNode.removeChild(existing);
    }
  }

  function initCreem(options) {
    creemConfig = Object.assign({}, creemConfig, options || {});
  }

  function openCreemCheckout(options) {
    return new Promise((resolve) => {
      if (creemState && !creemState.settled) {
        settleState(creemState, { status: 'cancelled', message: 'Superseded by a new Creem checkout.' });
      }

      const checkoutUrl = options && options.checkoutUrl;
      if (!checkoutUrl) {
        resolve({
          status: 'failed',
          errorMessage: 'Creem checkoutUrl is required by the default overlay bridge.',
        });
        return;
      }

      removeCreemOverlay();

      // 顶层覆盖层：z-index 拉满，确保稳定盖在 Flutter Web Canvas/HTML 之上
      const overlay = document.createElement('div');
      overlay.id = CREEM_MODAL_ID;
      overlay.style.cssText = [
        'position:fixed',
        'inset:0',
        'z-index:2147483647',
        'background:rgba(15,23,42,0.58)',
        'display:flex',
        'align-items:center',
        'justify-content:center',
        'padding:16px',
        'backdrop-filter:blur(2px)',
      ].join(';');

      const dialog = document.createElement('div');
      dialog.style.cssText = [
        'position:relative',
        'width:min(520px, 100%)',
        'height:min(760px, 92vh)',
        'background:#ffffff',
        'border-radius:16px',
        'overflow:hidden',
        'box-shadow:0 24px 64px rgba(0,0,0,0.28)',
      ].join(';');

      const closeBtn = document.createElement('button');
      closeBtn.type = 'button';
      closeBtn.setAttribute('aria-label', 'Close checkout');
      closeBtn.textContent = '×';
      closeBtn.style.cssText = [
        'position:absolute',
        'top:10px',
        'right:12px',
        'z-index:2',
        'width:32px',
        'height:32px',
        'border:none',
        'border-radius:9999px',
        'background:rgba(15,23,42,0.08)',
        'color:#0f172a',
        'font-size:20px',
        'line-height:1',
        'cursor:pointer',
      ].join(';');

      const iframe = document.createElement('iframe');
      iframe.src = checkoutUrl;
      iframe.allow = 'payment *; clipboard-write';
      iframe.style.cssText = 'width:100%;height:100%;border:0;display:block;background:#fff;';

      const state = {
        resolve,
        settled: false,
        cleanup() {
          window.removeEventListener('message', onMessage);
          window.removeEventListener('keydown', onKeyDown);
          removeCreemOverlay();
          if (creemState === state) creemState = null;
        },
      };
      creemState = state;

      function onKeyDown(e) {
        if (e.key === 'Escape') {
          settleState(state, { status: 'cancelled', message: 'User closed Creem checkout.' });
        }
      }

      // 严格校验 postMessage 来源：必须来自当前收银台 iframe 且 origin 命中白名单
      const allowedOrigins = new Set();
      try { allowedOrigins.add(new URL(checkoutUrl, window.location.href).origin); } catch (_) {}
      const resolvedSuccessUrl = (options && options.successUrl) || creemConfig.successUrl;
      if (resolvedSuccessUrl) {
        try { allowedOrigins.add(new URL(resolvedSuccessUrl, window.location.href).origin); } catch (_) {}
      }

      function onMessage(event) {
        if (!event || event.source !== iframe.contentWindow) return;
        if (allowedOrigins.size > 0 && !allowedOrigins.has(event.origin)) return;
        const data = event.data;
        if (!data || typeof data !== 'object') return;
        const type = String(data.type || data.event || '').toLowerCase();
        if (type === 'creem.checkout.completed' || type === 'checkout.completed' || type === 'payment.success') {
          settleState(state, {
            status: 'completed',
            checkoutId: data.checkoutId || data.checkout_id || (options && options.checkoutId) || null,
            transactionId: data.transactionId || data.order_id || null,
          });
        } else if (type === 'creem.checkout.closed' || type === 'checkout.closed') {
          settleState(state, { status: 'cancelled', message: 'User closed Creem checkout.' });
        } else if (type === 'creem.checkout.error' || type === 'checkout.error') {
          settleState(state, {
            status: 'failed',
            errorMessage: data.message || data.error || 'Creem checkout failed.',
          });
        }
      }

      iframe.addEventListener('error', () => {
        settleState(state, { status: 'failed', errorMessage: 'Failed to load Creem checkout page.' });
      });

      closeBtn.addEventListener('click', () => {
        settleState(state, { status: 'cancelled', message: 'User closed Creem checkout.' });
      });
      overlay.addEventListener('click', (e) => {
        if (e.target === overlay) {
          settleState(state, { status: 'cancelled', message: 'User closed Creem checkout.' });
        }
      });

      window.addEventListener('message', onMessage);
      window.addEventListener('keydown', onKeyDown);

      dialog.appendChild(closeBtn);
      dialog.appendChild(iframe);
      overlay.appendChild(dialog);
      document.body.appendChild(overlay);
    });
  }

  function handlePaddleEvent(event) {
    if (!paddleState || paddleState.settled || !event) return;
    const name = String(event.name || '');
    const data = event.data || {};
    if (name === 'checkout.completed') {
      settleState(paddleState, {
        status: 'completed',
        transactionId: data.transaction_id || data.id || null,
      });
    } else if (name === 'checkout.closed') {
      settleState(paddleState, {
        status: 'cancelled',
        message: 'User closed Paddle checkout.',
      });
    } else if (name === 'checkout.error') {
      settleState(paddleState, {
        status: 'failed',
        errorMessage: (data.error && data.error.detail) || data.detail || 'Paddle checkout error.',
      });
    }
  }

  function initPaddle(options) {
    paddleConfig = Object.assign({}, paddleConfig, options || {});
    if (!paddleConfig.clientToken) return;
    if (!window.Paddle) {
      throw new Error('Paddle.js is not loaded. Include https://cdn.paddle.com/paddle/v2/paddle.js.');
    }
    if (!paddleInitialized) {
      if (paddleConfig.sandbox && window.Paddle.Environment) {
        window.Paddle.Environment.set('sandbox');
      }
      window.Paddle.Initialize({
        token: paddleConfig.clientToken,
        eventCallback: handlePaddleEvent,
      });
      paddleInitialized = true;
    }
  }

  function openPaddleCheckout(options) {
    return new Promise((resolve) => {
      if (!window.Paddle || !paddleInitialized) {
        resolve({
          status: 'failed',
          errorMessage: 'Paddle.js is not initialized. Provide clientToken in PaddleWebConfig.',
        });
        return;
      }

      if (paddleState && !paddleState.settled) {
        settleState(paddleState, { status: 'cancelled', message: 'Superseded by a new Paddle checkout.' });
      }

      const state = {
        resolve,
        settled: false,
        cleanup() {
          if (paddleState === state) paddleState = null;
        },
      };
      paddleState = state;

      const settings = {
        displayMode: 'overlay',
        theme: (options && options.theme) || paddleConfig.theme || 'light',
        allowLogout: false,
      };
      if ((options && options.locale) || paddleConfig.locale) {
        settings.locale = options.locale || paddleConfig.locale;
      }
      if ((options && options.variant) || paddleConfig.variant) {
        settings.variant = options.variant || paddleConfig.variant;
      }
      if (options && options.successUrl) {
        settings.successUrl = options.successUrl;
      }

      const checkoutOptions = { settings };
      if (options && options.transactionId) {
        checkoutOptions.transactionId = options.transactionId;
      } else if (options && Array.isArray(options.items) && options.items.length > 0) {
        checkoutOptions.items = options.items;
      }
      if (options && options.customerEmail) {
        checkoutOptions.customer = { email: options.customerEmail };
      }
      if (options && options.customData) {
        checkoutOptions.customData = options.customData;
      }

      try {
        window.Paddle.Checkout.open(checkoutOptions);
      } catch (err) {
        settleState(state, {
          status: 'failed',
          errorMessage: err && err.message ? err.message : String(err),
        });
      }
    });
  }

  function closeCheckout(provider) {
    if (provider === 'creem') {
      settleState(creemState, { status: 'cancelled', message: 'Closed programmatically.' });
    } else if (provider === 'paddle') {
      if (window.Paddle && window.Paddle.Checkout && window.Paddle.Checkout.close) {
        try {
          window.Paddle.Checkout.close();
        } catch (_) {}
      }
      settleState(paddleState, { status: 'cancelled', message: 'Closed programmatically.' });
    }
  }

  window.CorePayWebBridge = {
    initCreem,
    initPaddle,
    openCreemCheckout,
    openPaddleCheckout,
    closeCheckout,
  };
})();
```

> **安全边界**：切勿将 Creem/Paddle 的 Secret API Key 放入 Flutter Web 或 JS 文件。Paddle 仅使用公开的 `clientToken`（`test_...` / `live_...`），下单均应在 `api_hub` Cloudflare Worker 中完成并校验 Supabase JWT。

## 🔗 标准使用约束与极简接线范例 (Usage Contract)

```dart
await Pay.initialize(
  service: WebPayService(
    appId: appId,
    supabaseClient: Supabase.instance.client,
    config: WebPayConfig(
      defaultProvider: WebPayProvider.creem,
      creem: const CreemWebConfig(testMode: kDebugMode),
      paddle: const PaddleWebConfig(clientToken: paddleClientToken, sandbox: kDebugMode),
      // 预留：接入 api_hub Cloudflare Worker 下单接口后打开
      sessionCreator: (req) async => throw UnimplementedError('Wire api_hub Worker API'),
    ),
  ),
  apiKey: '',
);
// 按商品 store_params['provider'] 自动路由到 Creem 或 Paddle 弹窗，两者可同时存在
final result = await Pay.purchase(product);
```

## 📚 完整 API 列表 (API Reference)

### 1. 枚举与模型
- `enum WebPayProvider { creem, paddle }`：Web 弹窗支付渠道枚举；提供 `static WebPayProvider? tryParse(String? raw)` 解析 `store_params['provider']`。
- `class WebCheckoutRequest`：传递给 `api_hub` Cloudflare Worker 的下单请求模型（`provider`, `appId`, `product`, `userId`, `accessToken`, `customerEmail`, `metadata`, `debug`, `toJson()`）。
- `class WebCheckoutSession`：Worker 返回的会话模型（`provider`, `checkoutId`, `checkoutUrl`, `transactionId`, `items`, `customerEmail`, `successUrl`, `customData`, `rawResponse`, `WebCheckoutSession.fromJson(...)`）。
- `enum WebCheckoutOutcomeStatus { completed, cancelled, failed }`：JS 弹窗终态枚举。
- `class WebCheckoutOutcome`：JS 弹窗结果封装（`status`, `transactionId`, `errorMessage`，工厂 `completed()` / `cancelled()` / `failed()`）。
- `class CreemWebConfig`：Creem 配置（`testMode`, `theme`, `successUrl`）。
- `class PaddleWebConfig`：Paddle Billing v2 配置（`clientToken`, `sandbox`, `theme`, `locale`, `variant`）。
- `class WebPayConfig`：统一配置（`defaultProvider`, `creem`, `paddle`, `sessionCreator`, `entitlementChecker`, `entitlementPollInterval`, `entitlementPollTimeout`, `jsBridgeName`）。
- `typedef WebCheckoutSessionCreator = Future<WebCheckoutSession> Function(WebCheckoutRequest request)`：预留的 Cloudflare Worker 下单回调。
- `typedef WebEntitlementChecker = Future<bool> Function(ProductInfo? product, WebCheckoutOutcome outcome)`：自定义权益确认回调。

### 2. 桥接与适配器
- `abstract class WebCheckoutBridge`：跨平台桥接契约（`initCreem`, `initPaddle`, `openCreemCheckout`, `openPaddleCheckout`, `closeCheckout`），由 `createWebCheckoutBridge()` 按条件导出自动选择 Web `dart:js_interop` 或 Stub 实现。
- `abstract class WebPayAdapter`：单渠道适配器抽象（`provider`, `isInitialized`, `initialize`, `openCheckout`, `dispose`）。
- `class CreemWebAdapter implements WebPayAdapter`：Creem 顶层弹窗适配器。
- `class PaddleWebAdapter implements WebPayAdapter`：Paddle Billing v2 顶层弹窗适配器。

### 3. 核心服务 (`WebPayService extends BasePayService`)
- `WebPayService({required String appId, required SupabaseClient supabaseClient, WebPayConfig config = const WebPayConfig(), bool debug = kDebugMode, Map<WebPayProvider, WebPayAdapter>? adapters})`：创建同时托管 Creem 与 Paddle 的 Web 支付服务。
- `WebPayConfig get config`：读取当前配置。
- `void setSessionCreator(WebCheckoutSessionCreator creator)`：运行时注入/替换 `api_hub` Worker 下单回调。
- `WebPayProvider resolveProvider(ProductInfo product)`：按 `product.storeParams['provider']` 路由渠道，缺省回落 `defaultProvider`。
- `WebPayAdapter adapterFor(WebPayProvider provider)`：获取指定渠道适配器实例。
- `Future<void> initialize({required String apiKey})`：独立初始化 Creem/Paddle 适配器并绑定 Supabase 登录态监听。
- `Future<List<ProductInfo>> enrichStoreProducts(List<ProductInfo> products)`：从 `store_params` 提取可选兜底展示价与币种。
- `Future<bool> syncActiveEntitlement()`：查询当前用户有效权益并更新 `hasActiveEntitlement`。
- `Future<PayResult> purchase(ProductInfo product)`：调用 `sessionCreator` 下单、拉起对应渠道顶层弹窗并在完成后轮询确认权益（超时返回 `PayStatus.pending`）。
- `Future<PayResult> openCheckout(WebCheckoutSession session, {ProductInfo? product})`：使用已有 `WebCheckoutSession` 直接唤起顶层收银台弹窗。
- `Future<PayResult> restorePurchases()`：Web 端映射为主动执行 `syncActiveEntitlement()`。
- `void dispose()`：关闭各渠道弹窗并释放监听资源。
