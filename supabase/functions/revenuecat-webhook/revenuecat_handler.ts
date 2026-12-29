import { SupabaseClient } from "jsr:@supabase/supabase-js@2";

/**
 * RevenueCat Webhook 事件核心字段定义
 * 参考文档: https://www.revenuecat.com/docs/integrations/webhooks/event-types-and-fields
 */
export interface RevenueCatEvent {
  id: string;
  type:
    | "INITIAL_PURCHASE"
    | "RENEWAL"
    | "NON_RENEWING_PURCHASE"
    | "CANCELLATION"
    | "UNCANCELLATION"
    | "EXPIRATION"
    | "BILLING_ISSUE"
    | "PRODUCT_CHANGE"
    | "TRANSFER"
    | "SUBSCRIPTION_PAUSED"
    | "SUBSCRIPTION_EXTENDED"
    | "EXPIRATION_EXTENDED"
    | "TEMPORARY_ENTITLEMENT_GRANT"
    | "TEST";
  app_id?: string;
  app_user_id?: string;
  aliases?: string[];
  original_app_user_id?: string;
  product_id?: string;
  new_product_id?: string;
  entitlement_id?: string;
  entitlement_ids?: string[];
  period_type?: string;
  purchased_at_ms?: number;
  grace_period_expires_date_ms?: number | null;
  expiration_at_ms?: number | null;
  auto_resume_at_ms?: number | null;
  store?: string;
  environment?: "SANDBOX" | "PRODUCTION";
  is_trial_conversion?: boolean;
  cancel_reason?:
    | "UNSUBSCRIBE"
    | "BILLING_ERROR"
    | "DEVELOPER_INITIATED"
    | "PRICE_INCREASE"
    | "CUSTOMER_SUPPORT"
    | "SUBSCRIPTION_PAUSED"
    | "UNKNOWN"
    | string;
  expiration_reason?: string;
  price?: number;
  price_in_purchased_currency?: number;
  currency?: string;
  transaction_id?: string;
  original_transaction_id?: string;
  transferred_from?: string[];
  transferred_to?: string[];
  country_code?: string;
  subscriber_attributes?: Record<string, { value: string; updated_at_ms?: number }>;
}

const TARGET_SCHEMA = "common";

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
function isUuid(val?: string | null): val is string {
  return Boolean(val && UUID_REGEX.test(val));
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

/** 规范化 RevenueCat 的商店与运行平台标识 */
function normalizeStore(storeRaw?: string): { store: string; platform: string } {
  const s = (storeRaw || "").toUpperCase();
  switch (s) {
    case "APP_STORE":
      return { store: "app_store", platform: "ios" };
    case "MAC_APP_STORE":
      return { store: "app_store", platform: "macos" };
    case "PLAY_STORE":
      return { store: "play_store", platform: "android" };
    case "STRIPE":
      return { store: "stripe", platform: "web" };
    case "AMAZON":
      return { store: "amazon", platform: "android" };
    case "PROMOTIONAL":
      return { store: "promotional", platform: "all" };
    default:
      return { store: s.toLowerCase() || "unknown", platform: "unknown" };
  }
}

/** 将客户端传入的 supabase_uid 解析为业务表主键 users.id */
async function resolveCommonUserId(
  supabase: SupabaseClient,
  appId: string,
  candidateUids: (string | undefined | null)[]
): Promise<string | null> {
  const validUuids = candidateUids.filter(isUuid);
  for (const uid of validUuids) {
    const { data } = await supabase
      .schema(TARGET_SCHEMA)
      .from("users")
      .select("id")
      .eq("app_id", appId)
      .or(`id.eq."${uid}",supabase_uid.eq."${uid}"`)
      .limit(1)
      .maybeSingle();
    if (data?.id) return data.id;
  }
  return null;
}

/** 按精确匹配 + Google Play 基础计划前缀兜底查询商品信息 */
async function findProduct(
  supabase: SupabaseClient,
  pid: string,
  platform: string,
  appId?: string | null
): Promise<{ app_id: string; reward_tier: string | null; type: string | null } | null> {
  let exactQuery = supabase
    .schema(TARGET_SCHEMA)
    .from("products")
    .select("app_id, reward_tier, type")
    .or(`store_product_id.eq."${pid}",code.eq."${pid}"`)
    .limit(1);
  if (appId) exactQuery = exactQuery.eq("app_id", appId);

  const { data: exact } = await exactQuery.maybeSingle();
  if (exact) return exact;

  const basePid = pid.split(":")[0];
  if (!basePid) return null;

  let prefixQuery = supabase
    .schema(TARGET_SCHEMA)
    .from("products")
    .select("app_id, reward_tier, type")
    .like("store_product_id", `${basePid}:%`)
    .limit(1);
  if (appId) prefixQuery = prefixQuery.eq("app_id", appId);
  if (platform !== "unknown" && platform !== "all") {
    prefixQuery = prefixQuery.eq("platform", platform);
  }

  const { data: prefix } = await prefixQuery.maybeSingle();
  return prefix || null;
}

async function recordWebhookResult(
  supabase: SupabaseClient,
  eventId: string | undefined,
  patch: {
    status: "processing" | "processed" | "ignored" | "failed";
    app_id?: string | null;
    user_id?: string | null;
    result?: Record<string, unknown>;
  }
): Promise<void> {
  if (!eventId) return;
  try {
    await supabase
      .schema(TARGET_SCHEMA)
      .from("webhook_events")
      .update({
        ...patch,
        updated_at: new Date().toISOString(),
      })
      .eq("event_id", eventId);
  } catch (err) {
    console.warn(`[Webhook:${TARGET_SCHEMA}] Failed to update webhook_events(${eventId}):`, err);
  }
}

/**
 * 统一 RevenueCat Webhook 事件处理器（单 common Schema，以 is_sandbox 区分真实与沙盒）
 *
 * 1. 使用 `common.webhook_events` 做事件级幂等去重与审计留痕；
 * 2. 支持商品精确匹配及 Google Play 订阅 `subId:basePlanId` 前缀兜底匹配；
 * 3. 输出结构化处理结果，便于快速排查与对账。
 */
export async function handleRevenueCatEvent(
  supabase: SupabaseClient,
  event: RevenueCatEvent
): Promise<Response> {
  const isSandbox = event.environment === "SANDBOX";

  // 1. 事件级幂等去重 & 处理占位
  if (event.id) {
    const { data: existing } = await supabase
      .schema(TARGET_SCHEMA)
      .from("webhook_events")
      .select("event_id, status")
      .eq("event_id", event.id)
      .maybeSingle();

    if (existing?.status === "processed" || existing?.status === "ignored") {
      return jsonResponse({ success: true, schema: TARGET_SCHEMA, duplicate: true, event_id: event.id });
    }

    await supabase.schema(TARGET_SCHEMA).from("webhook_events").upsert(
      {
        event_id: event.id,
        provider: "revenuecat",
        event_type: event.type,
        environment: event.environment ?? null,
        is_sandbox: isSandbox,
        status: "processing",
        updated_at: new Date().toISOString(),
      },
      { onConflict: "event_id" }
    );
  }

  try {
    const { store, platform } = normalizeStore(event.store);

    // 2. 三级推导定位目标 app_id (UUID)
    let appId: string | null = null;
    const attrAppId =
      event.subscriber_attributes?.["app_id"]?.value ||
      event.subscriber_attributes?.["$app_id"]?.value;
    if (isUuid(attrAppId)) appId = attrAppId;

    let matchedProduct: { app_id: string; reward_tier: string | null; type: string | null } | null = null;
    if (event.product_id) {
      matchedProduct = await findProduct(supabase, event.product_id, platform, appId);
      if (!appId && matchedProduct?.app_id && isUuid(matchedProduct.app_id)) {
        appId = matchedProduct.app_id;
      }
    }

    if (!appId) {
      const candidateIds = [
        event.app_user_id,
        ...(event.aliases || []),
        ...(event.transferred_to || []),
        ...(event.transferred_from || []),
      ].filter(isUuid);

      for (const uid of candidateIds) {
        const { data: u } = await supabase
          .schema(TARGET_SCHEMA)
          .from("users")
          .select("app_id")
          .or(`supabase_uid.eq."${uid}",id.eq."${uid}"`)
          .limit(1)
          .maybeSingle();
        if (u?.app_id && isUuid(u.app_id)) {
          appId = u.app_id;
          break;
        }
      }
    }

    if (!appId) {
      console.error(`[Webhook:${TARGET_SCHEMA}] Unable to resolve app_id for event ${event.id}`);
      await recordWebhookResult(supabase, event.id, {
        status: "ignored",
        result: { message: "Unable to resolve app_id" },
      });
      return jsonResponse({ success: false, schema: TARGET_SCHEMA, message: "Unable to resolve app_id" }, 200);
    }

    if (!matchedProduct && event.product_id) {
      matchedProduct = await findProduct(supabase, event.product_id, platform, appId);
    }

    // 3. 解析用户标识与商品权益规则
    const candidateUids = [event.app_user_id, ...(event.aliases || [])];
    const targetSupabaseUid = candidateUids.find(isUuid) || null;
    const commonUserId = await resolveCommonUserId(supabase, appId, candidateUids);
    const productRewardTier = matchedProduct?.reward_tier || null;
    const productType = matchedProduct?.type || null;

    const expireAt = event.expiration_at_ms ? new Date(event.expiration_at_ms).toISOString() : null;
    const originalTxId = event.original_transaction_id || event.transaction_id || "";
    const currentTxId = event.transaction_id || originalTxId;

    let resultSummary: Record<string, unknown> = {
      event_type: event.type,
      product_id: event.product_id ?? null,
      is_sandbox: isSandbox,
    };

    // 4. 核心支付生命周期事件处理
    switch (event.type) {
      case "INITIAL_PURCHASE":
      case "RENEWAL":
      case "NON_RENEWING_PURCHASE":
      case "PRODUCT_CHANGE": {
        const userIdForRpc = commonUserId || targetSupabaseUid;
        if (!userIdForRpc) {
          await recordWebhookResult(supabase, event.id, {
            status: "failed",
            app_id: appId,
            result: { error: "User UUID missing" },
          });
          return jsonResponse({ success: false, message: "User UUID missing" }, 500);
        }

        const productCode = event.new_product_id || event.product_id || "";
        const { data: provResult, error: provErr } = await supabase.schema(TARGET_SCHEMA).rpc("provision_entitlements", {
          p_app_id: appId,
          p_user_id: userIdForRpc,
          p_product_code: productCode,
          p_store: store,
          p_channel_transaction_id: currentTxId,
          p_original_transaction_id: originalTxId,
          p_total_amount: event.price_in_purchased_currency ?? event.price ?? 0,
          p_currency: event.currency || "USD",
          p_platform: platform,
          p_metadata: {
            revenuecat_event_id: event.id,
            revenuecat_event_type: event.type,
            environment: event.environment,
            period_type: event.period_type,
            country_code: event.country_code,
            is_trial_conversion: event.is_trial_conversion ?? false,
          },
          p_order_no: null,
          p_expire_at: expireAt,
        });

        if (provErr) throw provErr;

        console.info(
          `[Webhook:${TARGET_SCHEMA}] provision_entitlements -> user=${userIdForRpc}, product=${productCode}, sandbox=${isSandbox}, code=${provResult?.code}, order_no=${provResult?.data?.order_no}, product_matched=${provResult?.data?.product_matched}, entitlements_granted=${provResult?.data?.entitlements_granted}`
        );

        if (provResult && provResult.code !== 0) {
          console.warn(`[Webhook:${TARGET_SCHEMA}] provision_entitlements code=${provResult.code}:`, provResult.message);
          await recordWebhookResult(supabase, event.id, {
            status: "failed",
            app_id: appId,
            user_id: userIdForRpc,
            result: provResult,
          });
          return jsonResponse(provResult, 500);
        }

        if (provResult?.data?.entitlements_granted === 0 && productType !== "consumable") {
          console.warn(
            `[Webhook:${TARGET_SCHEMA}] No entitlements granted for non-consumable/subscription product=${productCode} (order_no=${provResult?.data?.order_no}). Check products.reward_tier configuration.`
          );
        }

        resultSummary = {
          ...resultSummary,
          order_no: provResult?.data?.order_no ?? null,
          is_duplicate_tx: provResult?.data?.is_duplicate ?? false,
          product_matched: provResult?.data?.product_matched ?? null,
          entitlements_granted: provResult?.data?.entitlements_granted ?? null,
        };
        break;
      }

      case "CANCELLATION": {
        if (event.cancel_reason === "CUSTOMER_SUPPORT") {
          const { data: revokeRes, error: revokeErr } = await supabase.schema(TARGET_SCHEMA).rpc("revoke_entitlements", {
            p_app_id: appId,
            p_channel_transaction_id: currentTxId || originalTxId,
            p_refund_amount: event.price_in_purchased_currency ?? event.price ?? null,
            p_refund_reason: "Store customer support refund (RevenueCat)",
          });
          if (revokeErr) throw revokeErr;
          resultSummary = { ...resultSummary, action: "refund_revoked", revokeRes };
          break;
        }

        let updateQuery = supabase
          .schema(TARGET_SCHEMA)
          .from("user_entitlements")
          .update({ is_auto_renewable: false, updated_at: new Date().toISOString() })
          .eq("app_id", appId);

        if (originalTxId) {
          updateQuery = updateQuery.eq("external_subscription_id", originalTxId);
        } else if (commonUserId && productRewardTier) {
          updateQuery = updateQuery.eq("user_id", commonUserId).eq("type", "membership").eq("code", productRewardTier);
        }
        await updateQuery;

        if (commonUserId) {
          await supabase.schema(TARGET_SCHEMA).from("entitlement_transactions").insert({
            app_id: appId,
            user_id: commonUserId,
            type: "membership",
            code: productRewardTier || event.entitlement_ids?.[0] || event.entitlement_id || "pro",
            tx_type: "cancel_auto_renew",
            delta: 0,
            is_sandbox: isSandbox,
            description: `Auto-renewal cancelled (${event.cancel_reason || "user_request"})`,
          });
        }
        resultSummary = { ...resultSummary, action: "cancel_auto_renew" };
        break;
      }

      case "UNCANCELLATION": {
        let query = supabase
          .schema(TARGET_SCHEMA)
          .from("user_entitlements")
          .update({ is_auto_renewable: true, status: "active", updated_at: new Date().toISOString() })
          .eq("app_id", appId);

        if (originalTxId) {
          query = query.eq("external_subscription_id", originalTxId);
        } else if (commonUserId && productRewardTier) {
          query = query.eq("user_id", commonUserId).eq("type", "membership").eq("code", productRewardTier);
        }
        await query;
        resultSummary = { ...resultSummary, action: "uncancellation" };
        break;
      }

      case "EXPIRATION": {
        let query = supabase
          .schema(TARGET_SCHEMA)
          .from("user_entitlements")
          .update({ status: "expired", is_auto_renewable: false, updated_at: new Date().toISOString() })
          .eq("app_id", appId);

        if (originalTxId) {
          query = query.eq("external_subscription_id", originalTxId);
        } else if (commonUserId && productRewardTier) {
          query = query.eq("user_id", commonUserId).eq("type", "membership").eq("code", productRewardTier);
        }
        await query;

        if (commonUserId) {
          await supabase.schema(TARGET_SCHEMA).from("entitlement_transactions").insert({
            app_id: appId,
            user_id: commonUserId,
            type: "membership",
            code: productRewardTier || event.entitlement_ids?.[0] || event.entitlement_id || "pro",
            tx_type: "expire",
            delta: 0,
            expire_after: new Date().toISOString(),
            is_sandbox: isSandbox,
            description: `Subscription expired (${event.expiration_reason || "period_ended"})`,
          });
        }
        resultSummary = { ...resultSummary, action: "expiration" };
        break;
      }

      case "TRANSFER": {
        const fromUid = (event.transferred_from || []).find(isUuid);
        const toUid = (event.transferred_to || []).find(isUuid);
        if (fromUid && toUid && fromUid !== toUid) {
          const { data: xferRes, error: xferErr } = await supabase.schema(TARGET_SCHEMA).rpc("transfer_entitlements", {
            p_app_id: appId,
            p_from_uid: fromUid,
            p_to_uid: toUid,
          });
          if (xferErr) throw xferErr;
          resultSummary = { ...resultSummary, action: "transfer", fromUid, toUid, xferRes };
        }
        break;
      }

      case "BILLING_ISSUE": {
        const { data: existingEnt } = await supabase
          .schema(TARGET_SCHEMA)
          .from("user_entitlements")
          .select("id, metadata")
          .eq("app_id", appId)
          .eq("external_subscription_id", originalTxId)
          .limit(1)
          .maybeSingle();

        if (existingEnt) {
          const mergedMetadata = {
            ...(typeof existingEnt.metadata === "object" && existingEnt.metadata !== null ? existingEnt.metadata : {}),
            billing_issue: true,
            grace_period_expires_at: event.grace_period_expires_date_ms
              ? new Date(event.grace_period_expires_date_ms).toISOString()
              : null,
            billing_issue_reported_at: new Date().toISOString(),
          };
          await supabase
            .schema(TARGET_SCHEMA)
            .from("user_entitlements")
            .update({ metadata: mergedMetadata, updated_at: new Date().toISOString() })
            .eq("id", existingEnt.id);
        }
        resultSummary = { ...resultSummary, action: "billing_issue" };
        break;
      }

      case "EXPIRATION_EXTENDED":
      case "SUBSCRIPTION_EXTENDED": {
        if (expireAt) {
          await supabase
            .schema(TARGET_SCHEMA)
            .from("user_entitlements")
            .update({ expire_at: expireAt, status: "active", updated_at: new Date().toISOString() })
            .eq("app_id", appId)
            .eq("external_subscription_id", originalTxId);
        }
        resultSummary = { ...resultSummary, action: "extended", expireAt };
        break;
      }

      case "SUBSCRIPTION_PAUSED": {
        await supabase
          .schema(TARGET_SCHEMA)
          .from("user_entitlements")
          .update({ status: "paused", is_auto_renewable: false, updated_at: new Date().toISOString() })
          .eq("app_id", appId)
          .eq("external_subscription_id", originalTxId);
        resultSummary = { ...resultSummary, action: "paused" };
        break;
      }
    }

    await recordWebhookResult(supabase, event.id, {
      status: "processed",
      app_id: appId,
      user_id: commonUserId || targetSupabaseUid,
      result: resultSummary,
    });

    return jsonResponse({ success: true, schema: TARGET_SCHEMA, event_id: event.id, ...resultSummary });
  } catch (error: unknown) {
    const errMsg = error instanceof Error ? error.message : String(error);
    await recordWebhookResult(supabase, event.id, {
      status: "failed",
      result: { error: errMsg },
    });
    throw error;
  }
}
