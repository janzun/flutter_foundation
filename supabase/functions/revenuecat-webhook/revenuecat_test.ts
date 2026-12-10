import { SupabaseClient } from "jsr:@supabase/supabase-js@2";
import { handleRevenueCatEvent, type RevenueCatEvent } from "./revenuecat_handler.ts";

/** 测试服事件处理器（锁定操作 common_test Schema） */
export function handleTestEvent(supabase: SupabaseClient, event: RevenueCatEvent): Promise<Response> {
  return handleRevenueCatEvent(supabase, "common_test", event);
}
