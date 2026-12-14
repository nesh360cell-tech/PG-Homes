const IST_OFFSET_MS = 5.5 * 60 * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;

export function istClock(now: Date): {
  year: number;
  month: number;
  day: number;
  hour: number;
} {
  const t = new Date(now.getTime() + IST_OFFSET_MS);
  return {
    year: t.getUTCFullYear(),
    month: t.getUTCMonth(),
    day: t.getUTCDate(),
    hour: t.getUTCHours(),
  };
}

/**
 * Whole days from today (India date) to the invoice due date.
 * Invoice.dueAt is a UTC calendar day in this codebase, so its UTC date is the due date.
 * 3 = due in three days, 0 = due today, -2 = two days overdue.
 */
export function daysUntilDue(dueAt: Date, now: Date): number {
  const p = istClock(now);
  const today = Date.UTC(p.year, p.month, p.day);
  const due = Date.UTC(
    dueAt.getUTCFullYear(),
    dueAt.getUTCMonth(),
    dueAt.getUTCDate(),
  );
  return Math.round((due - today) / DAY_MS);
}

/**
 * Offsets (days relative to due date) whose reminder should go out now.
 * Nothing is due before `sendHour` India time; after it, the offset stays due for
 * the rest of that day so an hourly job cannot miss it. Idempotency keys stop repeats.
 */
export function reminderOffsetsDue(
  dueAt: Date,
  offsets: readonly number[],
  now: Date,
  sendHour: number,
): number[] {
  if (istClock(now).hour < sendHour) return [];
  const days = daysUntilDue(dueAt, now);
  return offsets.includes(days) ? [days] : [];
}

/** Clean owner-entered offsets: integers within +/-30, unique, at most 5, nearest-first. */
export function sanitizeOffsets(input: readonly unknown[]): number[] {
  const set = new Set<number>();
  for (const item of input) {
    if (
      typeof item === "number" &&
      Number.isInteger(item) &&
      item >= -30 &&
      item <= 30
    ) {
      set.add(item);
    }
  }
  return [...set].sort((a, b) => b - a).slice(0, 5);
}
