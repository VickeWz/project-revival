import { useEffect, useRef, useState } from 'react';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { AskParentTime } from '@/components/AskParentTime';
import { EndUnlockButton } from '@/components/EndUnlockButton';
import { LockSettingsDrawer } from '@/components/LockSettingsDrawer';
import { MinutePicker } from '@/components/MinutePicker';
import { LockKeyhole, ShieldCheck, Unlock, Loader2 } from 'lucide-react';
import { useAuth } from '@/hooks/useAuth';
import { askForNotificationsOnce, useLocalNotifications } from '@/hooks/useLocalNotifications';
import { useSecondTicker } from '@/hooks/useSecondTicker';
import { usePhoneRules } from '@/components/DeviceRulesProvider';
import { supabase } from '@/integrations/supabase/client';
import { claimDailyScreenTimeOnce, dailyMaxReached, formatExpiry, type DailyClaim } from '@/lib/daily-screen-time';
import { formatClock, minutesUntil } from '@/lib/device-rules';
import { formatCountdown, lockModeOf, remainingSeconds } from '@/lib/screen-time';
import { activateTime, currentSession, endScreenTimeSession, endWindow, screenTimeAvailable, screenTimePlugin } from '@/services/screenTime';
import { endUnlockLive, startUnlockLive } from '@/services/unlockLive';

const MAX_ACTIVATION = 180;

/**
 * The balance card on Hem: how much time you have, unlocking it on iPhone,
 * and asking a parent for more. Balance logic and native calls are unchanged.
 */
export function ScreenTimeControl() {
  const { profile } = useAuth();
  const [balance, setBalance] = useState<number | null>(null);
  const { status, setStatus, limits, syncError } = usePhoneRules();
  const [minutes, setMinutes] = useState(15);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [budget, setBudget] = useState<DailyClaim | null>(null);
  const [now, setNow] = useState(Date.now());
  const available = screenTimeAvailable();
  const pending = useRef<{ id: string; minutes: number } | null>(null);
  const active = status ? remainingSeconds(status.expiresAt, now) : 0;
  // The countdown moves every second, computed from the absolute end time (the 3-second poll below
  // only reads the balance and the lock's status).
  useSecondTicker(status?.expiresAt ?? 0, setNow);
  // Notifications on the phone: before the unlock ends, before minutes run out, and a reminder to move.
  useLocalNotifications(profile?.role === 'child' ? profile.id : undefined, status, budget);
  // An unlock window may not reach into the next downtime (the server refuses it too).
  const nextDowntime = status?.nextDowntimeAt ?? 0;
  const untilDowntime = nextDowntime > 0 ? minutesUntil(nextDowntime, now) : Infinity;
  const maxMinutes = Math.min(MAX_ACTIVATION, balance ?? 0, untilDowntime);
  const chosen = pending.current ? pending.current.minutes : Math.max(1, Math.min(minutes, maxMinutes));

  // The running unlock on the lock screen (a Live Activity): shown while it runs, also after GameRun was
  // closed and opened again, and gone when it ends. The phone counts down by itself.
  const liveStart = useRef<{ id: string; at: number; minutes: number } | null>(null);
  const running = active > 0;
  useEffect(() => {
    if (!available) return;
    const id = status?.sessionId;
    const expiresAt = status?.expiresAt ?? 0;
    if (running && id && expiresAt > Date.now()) {
      const known = liveStart.current?.id === id ? liveStart.current : null;
      void startUnlockLive({
        sessionId: id,
        startedAt: known?.at ?? Date.now(),
        expiresAt,
        minutes: known?.minutes ?? Math.ceil((expiresAt - Date.now()) / 60_000),
        balance: balance ?? -1,
      });
    } else {
      void endUnlockLive();
    }
  }, [available, running, status?.sessionId, status?.expiresAt, balance]);

  useEffect(() => {
    if (!profile) return;
    let cancelled = false;
    let refreshing = false;
    const refresh = async () => {
      if (refreshing || document.visibilityState === 'hidden') return;
      refreshing = true;
      try {
        // Today's base time and the 48-hour expiry, at most once a minute (the database never gives twice).
        const daily = await claimDailyScreenTimeOnce(profile.id);
        if (daily && !cancelled) {
          setBudget(daily);
          if (daily.expiredMinutes > 0) toast(`${daily.expiredMinutes} min oanvänd grundtid från i går har gått ut`);
          if (daily.expiredOldMinutes > 0) toast(`${daily.expiredOldMinutes} min skärmtid har gått ut`, { description: 'Tid gäller i 48 timmar.' });
          if (daily.grantedMinutes > 0) toast.success(`+${daily.grantedMinutes} min grundtid för i dag`);
        }
        const { data, error: balanceError } = await supabase.from('screen_time_balance')
          .select('minutes_remaining').eq('user_id', profile.id).maybeSingle();
        if (balanceError) throw balanceError;
        if (!cancelled) setBalance(data?.minutes_remaining ?? 0);
        if (available) {
          const native = await screenTimePlugin.status();
          if (!cancelled) setStatus(native);
          const session = await currentSession(profile.id);
          // An unlock the child ended early that the database has not heard about yet (offline): tell it
          // again, so the minutes come back and a new unlock is possible. Never offered as a retry.
          if (session && session.id === native.endedSessionId) {
            const ended = await endScreenTimeSession(session.id).catch(() => null);
            if (ended && !cancelled) setBalance(ended.balance);
          } else if (session && session.device_id === native.deviceId && session.id !== native.sessionId && !cancelled) {
            pending.current = { id: session.id, minutes: session.minutes };
            setMinutes(session.minutes);
            setError('Tiden är reserverad. Tryck på Försök igen för att slutföra upplåsningen.');
          }
        }
      } catch (e) {
        if (!cancelled) setError(e instanceof Error ? e.message : 'Kunde inte läsa skärmtiden.');
      } finally { refreshing = false; }
    };
    void refresh();
    const interval = setInterval(() => { setNow(Date.now()); void refresh(); }, 3000);
    window.addEventListener('focus', refresh);
    document.addEventListener('visibilitychange', refresh);
    return () => { cancelled = true; clearInterval(interval); window.removeEventListener('focus', refresh); document.removeEventListener('visibilitychange', refresh); };
  }, [profile?.id, available]);

  const perform = async (action: () => Promise<void>) => {
    if (busy) return;
    setBusy(true); setError('');
    try { await action(); }
    catch (e) { setError(e instanceof Error ? e.message : 'Kunde inte ändra skärmtiden.'); }
    finally { setBusy(false); }
  };
  const activate = () => perform(async () => {
    const request = pending.current ?? { id: crypto.randomUUID(), minutes: chosen };
    pending.current = request;
    const session = await activateTime(request.id, request.minutes);
    liveStart.current = { id: session.id, at: Date.now(), minutes: session.minutes };
    setBalance(session.balance_after);
    setStatus(await screenTimePlugin.status());
    pending.current = null;
    setNow(Date.now());
    void askForNotificationsOnce(profile?.id);
  });
  // Ends the running unlock now: the phone first, so the apps lock at once; then the database gives
  // back the unused minutes.
  const endUnlock = () => perform(async () => {
    const id = status?.sessionId;
    if (!id || !status || status.expiresAt <= Date.now()) return;
    setStatus(await endWindow(id));
    void endUnlockLive(id);
    setNow(Date.now());
    try {
      const ended = await endScreenTimeSession(id);
      if (ended) {
        setBalance(ended.balance);
        toast.success('Skärmtiden är avslutad', {
          description: ended.refundedMinutes > 0 ? `${ended.refundedMinutes} min tillbaka till ditt saldo.` : undefined,
        });
      } else {
        toast('Skärmtiden är avslutad', { description: 'Minuterna som var kvar kunde inte läggas tillbaka.' });
      }
    } catch {
      // Locked already; the next refresh tells the database again (endedSessionId).
      toast('Skärmtiden är avslutad', { description: 'Minuterna som var kvar kommer tillbaka när du har internet.' });
    }
  });
  const canActivate = !!pending.current || (Number.isInteger(chosen) && chosen >= 1 && chosen <= maxMinutes);
  const mode = status ? lockModeOf(status) : 'selected';
  const allowed = status?.allowedCount ?? 0;
  // Every change to the lock goes through the sheet, which asks for a parent's code first.
  const [settingsOpen, setSettingsOpen] = useState(false);
  const pickAllowed = () => void perform(async () => setStatus(await screenTimePlugin.selectAllowedApps()));
  const pickBlocked = () => void perform(async () => setStatus(await screenTimePlugin.selectApps()));

  return (
    <section aria-labelledby="balance-heading" className="card-metal space-y-5 rounded-3xl p-5">
      <div>
        <h2 id="balance-heading" className="text-sm font-semibold text-muted-foreground">Din skärmtid</h2>
        <p className="mt-1 font-display text-5xl font-bold tabular-nums text-primary">
          {balance === null ? '—' : balance}
          <span className="ml-2 text-xl font-semibold text-muted-foreground">min</span>
        </p>
        <BudgetNote budget={budget} balance={balance} />
      </div>

      {error && <p role="alert" className="text-sm text-destructive">{available ? error : 'Kunde inte läsa saldot.'}</p>}

      {!available ? (
        <p className="text-sm text-muted-foreground">Upplåsning av appar fungerar bara i iPhone-appen.</p>
      ) : !status?.authorized ? (
        <div className="space-y-2">
          <Button variant="outline" className="h-12 w-full" disabled={busy} onClick={() => void perform(async () => setStatus(await screenTimePlugin.authorize()))}>
            <ShieldCheck className="h-4 w-4" />Godkänn med förälder
          </Button>
          <p className="text-xs text-muted-foreground">
            Första gången behöver en förälder godkänna Skärmtid på den här telefonen. Efter det kan bara en förälder ta bort GameRun.
          </p>
        </div>
      ) : mode === 'all' && status.needsAllowedApps ? (
        <div className="space-y-2">
          <Button variant="outline" className="h-12 w-full" disabled={busy} onClick={() => setSettingsOpen(true)}>
            <ShieldCheck className="h-4 w-4" />Välj alltid tillåtna appar med förälder
          </Button>
          <p className="text-xs text-muted-foreground">
            Telefonen låses utom de appar ni väljer. GameRun måste vara med, annars kan du inte tjäna tid.
          </p>
        </div>
      ) : mode === 'selected' && status.selectionCount === 0 ? (
        <Button variant="outline" className="h-12 w-full" disabled={busy} onClick={() => setSettingsOpen(true)}>
          <LockKeyhole className="h-4 w-4" />Välj appar med förälder
        </Button>
      ) : status.downtimeActive ? (
        <div role="status" className="rounded-2xl bg-muted/60 p-4 text-center">
          <p className="font-semibold">Skärmfri tid</p>
          <p className="text-sm text-muted-foreground">
            {status.downtimeEndsAt
              ? `Telefonen är låst till ${formatClock(status.downtimeEndsAt)}. Du kan låsa upp igen efter det.`
              : 'Telefonen är låst just nu. Du kan låsa upp igen efter skärmfri tid.'}
          </p>
        </div>
      ) : active > 0 ? (
        <div className="rounded-2xl bg-primary/10 p-4 text-center">
          <p className="text-sm text-muted-foreground">Apparna är upplåsta</p>
          {/* role="timer": updates every second without being read aloud each time. */}
          <p role="timer" aria-label="Tid kvar" className="font-display text-4xl font-bold tabular-nums text-foreground">
            {formatCountdown(active)}
          </p>
          <p className="text-xs text-muted-foreground">kvar</p>
          <EndUnlockButton expiresAt={status.expiresAt} busy={busy} onEnd={() => void endUnlock()} />
        </div>
      ) : maxMinutes < 1 && !pending.current ? (
        <p className="rounded-2xl bg-muted/60 p-4 text-sm text-muted-foreground">
          {(balance ?? 0) >= 1 && untilDowntime < 1
            ? `Skärmfri tid börjar ${formatClock(nextDowntime)}. Du kan låsa upp igen efter den.`
            : 'Du har ingen tid att låsa upp just nu. Rör på dig eller lös uppgifter för att tjäna mer.'}
        </p>
      ) : (
        <div className="space-y-4">
          <MinutePicker
            label="Minuter att låsa upp"
            value={chosen}
            onChange={setMinutes}
            min={1}
            max={Math.max(1, maxMinutes)}
            disabled={busy || !!pending.current}
          />
          <Button className="h-14 w-full text-base" disabled={busy || !canActivate} onClick={() => void activate()}>
            {busy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Unlock className="h-4 w-4" />}
            {pending.current ? 'Försök igen' : `Lås upp ${chosen} min`}
          </Button>
          <p className="text-center text-xs text-muted-foreground">
            {mode === 'all'
              ? `Telefonen är låst utanför tiden, utom ${allowed} alltid ${allowed === 1 ? 'tillåten' : 'tillåtna'}.`
              : `${status.selectionCount} valda appar och kategorier är spärrade utanför tiden.`}
            {untilDowntime <= MAX_ACTIVATION && ` Skärmfri tid börjar ${formatClock(nextDowntime)}.`}
          </p>
        </div>
      )}

      {syncError && available && status?.authorized && <p className="text-xs text-destructive">{syncError}</p>}

      <div className="space-y-1 border-t border-border pt-3">
        <AskParentTime />
        {available && status?.authorized && active === 0 && status.lockMode && (
          <LockSettingsDrawer
            status={status}
            busy={busy}
            error={error}
            open={settingsOpen}
            onOpenChange={setSettingsOpen}
            onSetMode={(next) => void perform(async () => setStatus(await screenTimePlugin.setLockMode({ mode: next })))}
            onSelectAllowed={pickAllowed}
            onSelectBlocked={pickBlocked}
            limits={limits}
            onSelectLimit={(limit) => void perform(async () => setStatus(await screenTimePlugin.selectLimitApps({ limitId: limit.id, name: limit.name })))}
          />
        )}
      </div>
    </section>
  );
}

/** When minutes next run out (they last 48 hours) and how far today's max has come. */
function BudgetNote({ budget, balance }: { budget: DailyClaim | null; balance: number | null }) {
  if (!budget) return null;
  const expiring = budget.nextExpiryAt !== null && budget.nextExpiryMinutes > 0 && (balance ?? 0) > 0;
  const max = budget.maxDailyMinutes;
  if (!expiring && max === null) return null;
  return (
    <div className="mt-2 space-y-0.5 text-sm">
      {expiring && (
        <p className="text-muted-foreground">
          {Math.min(budget.nextExpiryMinutes, balance ?? 0)} min går ut {formatExpiry(budget.nextExpiryAt!)}
        </p>
      )}
      {max !== null && (
        dailyMaxReached(budget)
          ? <p className="font-semibold text-foreground">Dagens max ({max} min) är nått. Ny tid sparas från i morgon.</p>
          : <p className="text-muted-foreground">Dagens max: {budget.receivedToday} av {max} min</p>
      )}
    </div>
  );
}
