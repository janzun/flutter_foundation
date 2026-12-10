import { SupabaseClient } from "jsr:@supabase/supabase-js@2";
import { handleRevenueCatEvent, type RevenueCatEvent } from "./revenuecat_handler.ts";

export type { RevenueCatEvent };

/** 正式服事件处理器（锁定操作 common Schema） */
export function handleProdEvent(supabase: SupabaseClient, event: RevenueCatEvent): Promise<Response> {
  return handleRevenueCatEvent(supabase, "common", event);
}
