# Later milestones

Status reviewed against the `0.2.248-dev` working tree on 2 December 2026. See the [implementation matrix](IMPLEMENTATION_MATRIX.md#current-status) for the local crafting baseline and desktop and native evidence.

## Milestone 2 · Account inventory and mail

| Area | Implemented | Remaining |
| --- | --- | --- |
| Inventory and requests | All Characters and Account stock use FluxUI's selected provider. Stock requests can split eligible holdings across characters. The UI shows Bags, Bank, Mail and Warband where supported. The optional Baganator entry follows its selected character. | Validate both inventory-provider paths and optional Baganator entry on each supported client. |
| Recipes and crafters | Same-world recorded recipes, scoped crafter priorities, alias resolution, saved yield and cooldown data, and native crafting handoffs are wired. An owned profession scan can refresh its qualified records. | Observe each owner's profession for recipes that cannot yet be associated with an eligible character. Verify login, cooldown and Retail native confirmation paths in-game. |
| Tracked mail | Requests persist source, recipient and delivery progress. The mailbox can prepare, send and collect eligible parcels through FluxUI. The pending button guides pickup and the next character's action. | Exercise the full native send, acknowledgement, login and collection loop with both inventory providers, including split stacks, returns and expired mail. |

## Milestone 3 · Cross-character production

| Area | Implemented | Remaining |
| --- | --- | --- |
| Route comparison | Routes consider eligibility, recorded yield, cooldowns, carried and remote stock, reserved inputs, recursive producers and qualified vendor or auction estimates. Crafting honors explicit priority and readiness. | Compare whole routes with postage, variant-specific transfer eligibility and destination costs included consistently. Qualify shared cooldown pools where the client supplies enough evidence. |
| Assigned work | Accepted requests can stage actor-specific prerequisite crafts, material transfers and purchases. The assigned character receives eligible queue or native actions through FluxUI follow-up. | Validate a full multi-alt route through procurement, intermediate crafting and final delivery. Verify variant-sensitive and native-only routes on each relevant client. |
| Shipment and completion | Compatible tracked material attachments can share a draft. Saved envelope and carried evidence gate receipt credit. Accepted orders preserve their recipient, and linked work remains pending until its delivery is confirmed. | Verify native batching, interrupted sends, partial collection and reload recovery. |

## Milestone 4 · Account provisioning

| Area | Implemented | Remaining |
| --- | --- | --- |
| Effective restock | FluxUI owns local targets and the addon shows account character restock profiles. Existing reservations and per-order holds protect stock in supported routes. | Sustained account demand remains future work. |
| Shared procurement | Local and assigned craft procurement has quantity and receipt checks. The local auction bridge applies approved spending limits, available money and live offer validation. | Extend those safeguards to recurring account procurement and shared shipments across independent jobs. |
| Isolation | Active orders, priorities and source eligibility use client and world identity checks. Bounded supply search rejects cyclic routes and respects reservations. | Validate account, client, market and world isolation for ongoing provisioning, including conflicting destinations and allocation loops. |
