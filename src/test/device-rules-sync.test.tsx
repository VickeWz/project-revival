import { cleanup, renderHook, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { ScreenTimeStatus } from "@/services/screenTime";
import { useState } from "react";

const mocks = vi.hoisted(() => ({ enabled: true, limitError: false, event: () => {}, setDowntime: vi.fn(), setLimits: vi.fn() }));
vi.mock("@/integrations/supabase/client", () => ({ supabase: {
  from: (table: string) => ({ select: () => ({ eq: () => Promise.resolve(table === "downtime_schedules"
    ? { data: [{ start_time: "21:00", end_time: "07:00", days_enabled: ["Sat"], is_enabled: mocks.enabled }], error: null }
    : { data: [], error: mocks.limitError ? new Error("limit read failed") : null }) }) }),
  channel: () => {
    const channel = { on: (_type: string, _filter: unknown, callback: () => void) => { mocks.event = callback; return channel; }, subscribe: () => channel };
    return channel;
  }, removeChannel: vi.fn(),
} }));
vi.mock("@/services/screenTime", () => ({ screenTimePlugin: { setDowntime: mocks.setDowntime, setLimits: mocks.setLimits } }));
import { useDeviceRules } from "@/hooks/useDeviceRules";

const initial: ScreenTimeStatus = { authorized: true, selectionCount: 1, lockMode: "all", deviceId: "device-1", expiresAt: 0, sessionId: "", configured: true, downtimeJson: "[]", limitsJson: "[]" };
function useSyncedRules() {
  const [status, setStatus] = useState(initial);
  return useDeviceRules("child-1", status, setStatus);
}
describe("child receives parent downtime changes", () => {
  beforeEach(() => {
    vi.clearAllMocks(); mocks.enabled = true; mocks.limitError = false;
    mocks.setDowntime.mockImplementation(async ({ json }: { json: string }) => ({ ...initial, downtimeJson: json }));
    mocks.setLimits.mockResolvedValue(initial);
  });
  afterEach(cleanup);
  it("sends on and then an empty schedule on off, without restarting app limits", async () => {
    renderHook(useSyncedRules);
    await waitFor(() => expect(mocks.setDowntime).toHaveBeenCalledWith({ json: '[{"weekdays":[7],"start":1260,"end":420}]' }));
    mocks.enabled = false;
    mocks.event();
    await waitFor(() => expect(mocks.setDowntime).toHaveBeenCalledWith({ json: "[]" }));
    expect(mocks.setLimits).not.toHaveBeenCalled();
  });
  it("applies downtime even when the app-limit read fails", async () => {
    vi.spyOn(console, "error").mockImplementation(() => {});
    mocks.limitError = true;
    renderHook(useSyncedRules);
    await waitFor(() => expect(mocks.setDowntime).toHaveBeenCalledTimes(1));
    expect(mocks.setLimits).not.toHaveBeenCalled();
    vi.restoreAllMocks();
  });
});