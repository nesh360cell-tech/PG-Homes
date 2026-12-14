export function rentPeriodEnd(periodStart: Date, anchorDay: number): Date {
  const targetMonth = new Date(
    Date.UTC(periodStart.getUTCFullYear(), periodStart.getUTCMonth() + 1, 1),
  );
  const lastDay = new Date(
    Date.UTC(targetMonth.getUTCFullYear(), targetMonth.getUTCMonth() + 1, 0),
  ).getUTCDate();
  targetMonth.setUTCDate(Math.min(anchorDay, lastDay));
  return targetMonth;
}

export function rentPeriodStart(
  checkIn: Date,
  date: Date,
  anchorDay: number,
): Date {
  let periodStart = new Date(
    Date.UTC(checkIn.getUTCFullYear(), checkIn.getUTCMonth(), checkIn.getUTCDate()),
  );
  for (let count = 0; count < 240; count += 1) {
    const next = rentPeriodEnd(periodStart, anchorDay);
    if (date < next) return periodStart;
    periodStart = next;
  }
  throw new Error('Rent period exceeds supported allocation duration');
}

export function proratedRent(
  monthlyRentPaise: bigint,
  periodStart: Date,
  partialEnd: Date,
  fullPeriodEnd: Date,
): bigint {
  const elapsedDays = BigInt(
    Math.max(
      0,
      Math.round((partialEnd.getTime() - periodStart.getTime()) / 86_400_000),
    ),
  );
  const periodDays = BigInt(
    Math.max(
      1,
      Math.round((fullPeriodEnd.getTime() - periodStart.getTime()) / 86_400_000),
    ),
  );
  const numerator = monthlyRentPaise * elapsedDays;
  return (numerator + periodDays / 2n) / periodDays;
}
