# Domestique on the Outpost event bus

This is Domestique's side of the event bus: what it sends and what it receives. Each Outpost app keeps a document like this, so related apps can read each other's and build against them without a central contract.

The transport is outpost-service-spec §19: NATS JetStream, CloudEvents 1.0 in JSON, subjects `outpost.<app>.<object>.<action>`, type `outpost.<app>.<object>.<action>.v1`. `outpostuser` is the Outpost username the event is for, and `subject` is the object's id. Delivery is at least once: consumers deduplicate on the publishing app and `id`, and a `.v2` or an unknown type is ignored.

Status: live when Outpost runs the bus (`OUTPOST_BUS_URL` set). Without it Domestique carries on as before, and catches up when the bus appears.

## Who and where

Domestique is a single-athlete service. `outpostuser` is its owner: `DOMESTIQUE_OWNER` when that is set, and otherwise the first user the login gateway vouches for, who stays the owner whoever opens the app later. Until there is one, events wait in the outbox. Card links use `DOMESTIQUE_PUBLIC_URL` when it is set, and otherwise the address the gateway forwarded that request to (`X-Forwarded-Proto` and `X-Forwarded-Host`). When the address changes, every card is sent again.

## Sends: cards

A **card** is a small, display-only picture of one planned workout: a planned bike ride, or a strength session planned from a template. Domestique publishes one when a plan is made, moved, renamed or done, so a calendar can link a time block to it and keep the block on the plan's day.

| Event | `subject` | `data` |
| --- | --- | --- |
| `outpost.domestique.card.changed` | the plan id | the card |
| `outpost.domestique.card.deleted` | the plan id | `{"id": "ride-9f2c…", "version": 4}` |

```json
{
  "id": "ride-9f2c41d07a3be815",
  "kind": "ride",
  "title": "Zwift: Jungle Circuit",
  "status": "open",
  "url": "https://domestique.example.ts.net/",
  "date": "2026-12-09",
  "minutes": 60,
  "within": "outside",
  "version": 2
}
```

| Field | Meaning |
| --- | --- |
| `id` | The plan's id: `ride-…` for a ride, `lift-…` for a strength session. It stays the same when the plan is changed, replanned on its day or moved to another day. It is the id in REST (`GET /v1/ride-plans/{date}`, `GET /v1/plans/{date}`). |
| `kind` | `ride` or `strength`. |
| `title` | The ride's name, or the strength template's name. |
| `status` | `open`, `active` or `done`, as below. |
| `url` | Domestique's Today screen, which shows the day's plan. Left out until Domestique knows its address. |
| `date` | The day the workout is planned for, in the athlete's zone (`DOMESTIQUE_TZ`). Domestique plans by day, so it never sends `due`. |
| `minutes` | How long the workout takes, so a calendar can find the time (Span proposes a slot). A ride sends its planned length. A strength session sends an estimate from its template: 45 seconds a set plus the exercise's rest, rounded up to five minutes, from 15 to 180. |
| `within` | Always `outside`: workouts go outside working hours. |
| `version` | Rises by one with each event for the plan, deletions included. |

### Status

| `status` | When |
| --- | --- |
| `open` | Planned, nothing recorded that day yet. |
| `active` | A strength session is being logged in the app that day. |
| `done` | A ride (`ride` or `virtual_ride`) was recorded on the day of a planned ride, or a strength workout (a session finished in the app, or a `strength` activity) on the day of a planned session. |

A plan never becomes `cancelled`: removing one sends `card.deleted`.

### When cards are sent

- Triggers note every change to a plan, and every workout recorded, moved or removed, in the same transaction as the change. The publisher turns those notes into events every two seconds and sends them in order. A resend after a crash carries the same `id`.
- Only a change to the card sends one: a new day, name, length, status, or a template's exercises (which change a session's estimate). A ride's intensity, target and notes stay in Domestique.
- A plan dated before yesterday that never had a card gets none, so old plans aren't replayed onto the bus.

## Receives

Domestique subscribes to `outpost.span.block.moved` only (consumer `domestique-span-block-moved`).

| Event | What Domestique does |
| --- | --- |
| `outpost.span.block.moved` | When `data.source.app` is `domestique` and `outpostuser` is Domestique's user, the plan `data.source.id` names moves to the block's new day: `start` for an all-day block, or the day `start` falls on in `DOMESTIQUE_TZ` for a timed one. Its next card carries the new `date`. Nothing moves when the plan is already on that day (so a move Domestique caused doesn't loop), when the block repeats (`rrule`), when the plan or the new day is in the past, or when the new day already has a plan of that kind. |

Domestique ignores `block.done`: a plan is done when a workout is recorded, not when it is ticked off elsewhere.

## Linking to a plan

An app that books time links a block to a plan through its card: `source = {"app": "domestique", "id": "ride-9f2c41d07a3be815"}`. Span does this on its own from `minutes`: it proposes a slot on the plan's day, and once it is accepted the block follows the plan when it moves. Moving the plan in Domestique (the ride sheet's Day field, `POST /v1/ride-plans/{date}/move`, `POST /v1/plans/{date}/move`, or MCP's `move_planned_workout`) keeps the id, so the block moves with it.
