import { createContext, useContext, useEffect, useState, type ReactNode } from "react";
import { useAuth } from "@/hooks/useAuth";
import { useDeviceRules, type LimitInfo } from "@/hooks/useDeviceRules";
import { screenTimeAvailable, screenTimePlugin, type ScreenTimeStatus } from "@/services/screenTime";

const DeviceRulesContext = createContext<{
  status: ScreenTimeStatus | null;
  setStatus: (status: ScreenTimeStatus) => void;
  limits: LimitInfo[];
  syncError: string;
}>({ status: null, setStatus: () => {}, limits: [], syncError: "" });

/** Lives above child routes, so leaving Home cannot stop receiving parent rules. */
export function DeviceRulesProvider({ children }: { children: ReactNode }) {
  const { profile } = useAuth();
  const [status, setStatus] = useState<ScreenTimeStatus | null>(null);
  const [statusError, setStatusError] = useState("");
  const childId = profile?.role === "child" ? profile.id : undefined;
  const { limits, syncError } = useDeviceRules(childId, status, setStatus);

  useEffect(() => {
    setStatus(null);
    setStatusError("");
    if (!childId || !screenTimeAvailable()) return;
    let cancelled = false;
    let running = false;
    const refresh = async () => {
      if (running || document.visibilityState === "hidden") return;
      running = true;
      try {
        const next = await screenTimePlugin.status();
        if (!cancelled) { setStatus(next); setStatusError(""); }
      } catch {
        if (!cancelled) setStatusError("Telefonens skärmtidsinställningar kunde inte läsas.");
      } finally { running = false; }
    };
    void refresh();
    const timer = setInterval(() => void refresh(), 3000);
    window.addEventListener("focus", refresh);
    document.addEventListener("visibilitychange", refresh);
    return () => {
      cancelled = true;
      clearInterval(timer);
      window.removeEventListener("focus", refresh);
      document.removeEventListener("visibilitychange", refresh);
    };
  }, [childId]);

  return <DeviceRulesContext.Provider value={{ status, setStatus, limits, syncError: syncError || statusError }}>{children}</DeviceRulesContext.Provider>;
}

export const usePhoneRules = () => useContext(DeviceRulesContext);