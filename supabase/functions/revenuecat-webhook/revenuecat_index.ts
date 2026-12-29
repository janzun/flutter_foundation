import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";
import { handleRevenueCatEvent, type RevenueCatEvent } from "./revenuecat_handler.ts";

interface RevenueCatWebhookPayload {
  api_version: string;
  event: RevenueCatEvent;
}

/**
 * RevenueCat Webhook 统一入口（验签并统一分发至 common Schema）
 *
 * 环境区分不再依赖客户端 debug 属性分流，而是由服务端依据 event.environment === "SANDBOX"
 * 写入 is_sandbox 字段，彻底解决 Apple 提审使用 Sandbox 测试 Release 包时的路由冲突。
 */
Deno.serve(async (req: Request) => {
  // 1. 仅接受 POST 请求
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { "Content-Type": "application/json" },
    });
  }

  // 2. 鉴权校验：支持 Authorization Bearer Token 或自定义 X-RevenueCat-Webhook-Secret 头
  const webhookSecret = Deno.env.get("REVENUECAT_WEBHOOK_SECRET");
  if (!webhookSecret) {
    console.warn("[Webhook] REVENUECAT_WEBHOOK_SECRET is not configured!");
  } else {
    const authHeader = req.headers.get("Authorization") || "";
    const customHeader = req.headers.get("X-RevenueCat-Webhook-Secret") || "";
    const bearerToken = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : authHeader.trim();

    if (bearerToken !== webhookSecret && customHeader !== webhookSecret) {
      console.warn("[Webhook] Unauthorized request rejected");
      return new Response(JSON.stringify({ error: "Unauthorized" }), {
        status: 401,
        headers: { "Content-Type": "application/json" },
      });
    }
  }

  // 3. 解析 JSON 请求体
  let payload: RevenueCatWebhookPayload;
  try {
    payload = await req.json();
  } catch (err) {
    console.error("[Webhook] Invalid JSON:", err);
    return new Response(JSON.stringify({ error: "Invalid JSON" }), {
      status: 400,
      headers: { "Content-Type": "application/json" },
    });
  }

  const event = payload?.event;
  if (!event || !event.type) {
    return new Response(JSON.stringify({ message: "Ignored: missing event" }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  }

  // 4. RevenueCat 控制台 "Send Test Event" 连通性测试直接放行
  if (event.type === "TEST") {
    return new Response(JSON.stringify({ success: true, message: "Webhook test verified" }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  }

  // 使用 Service Role 客户端以绕过 RLS，安全调用底层发权 RPC
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!
  );

  // 5. 统一写入 common Schema（真实/沙盒环境由 event.environment -> is_sandbox 标识）
  try {
    console.info(`[Webhook] Processing ${event.type} (id: ${event.id}, env: ${event.environment ?? "UNKNOWN"}) -> common`);
    return await handleRevenueCatEvent(supabase, event);
  } catch (error: unknown) {
    const errMsg = error instanceof Error ? error.message : String(error);
    console.error(`[Webhook] Error for event ${event.id}:`, errMsg);
    // 返回 500 触发 RevenueCat 指数退避重试，避免偶发网络/数据库抖动丢单
    return new Response(JSON.stringify({ success: false, error: errMsg }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  }
});
