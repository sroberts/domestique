// The phone nudges Settings offers, in the order it lists them.
import type { NotificationSettings } from './types';

export type NudgeKey = keyof Omit<NotificationSettings, 'available' | 'evening_at'>;

export const NUDGES: { key: NudgeKey; label: string; note: string }[] = [
  { key: 'call', label: "Today's call", note: 'Once Whoop has scored your recovery, the call for the day.' },
  { key: 'bedtime', label: 'Bedtime', note: 'Half an hour before the Bed by time on Today.' },
  { key: 'checkin', label: 'Ride check-in', note: 'A few minutes after a ride lands, until you say how it went.' },
  { key: 'evening', label: 'Evening log', note: "At the time below, if the evening isn't logged yet." },
];
