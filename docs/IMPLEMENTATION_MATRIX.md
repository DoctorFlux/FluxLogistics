# Implementation and validation

## 12 December 2026 Stockpile cards and bulk fills

The Stockpile toolbar confirms either all configured targets or the selected category. Each eligible item uses the existing per-target crafting or purchase plan with its own assignment and bounds. Bulk auction lookups run in sequence. Buy actions continue in Flux Shopping List, with local merchant tasks left in the existing queue. The card grid reserves separate price and action rows and adapts to viewport size. [Client evidence](CLIENT_EVIDENCE.md#12-december-2026-stockpile-cards-and-bulk-fills)

## 12 December 2026 Auction side window and active Stockpile quote refresh

The Auction House Stockpile button opens the separate Flux Account Inventory host. The Stockpile List retains its own shopping scope. Repricing an active target expires the prepared quote. Explicit review can rebuild an untouched direct offer, while actual purchases require the newly displayed Buy action. Material procurers recheck the full fill cap and their individual approved spending. [Client evidence](CLIENT_EVIDENCE.md#12-december-2026-auction-side-window-and-active-stockpile-quote-refresh)

## 12 December 2026 Stockpile card prices and return navigation

Stockpile cards save a single per-unit cap from the gold, silver and copper fields. Pending purchase protection keeps an approved target and cap stable. The standalone Stockpile window and the embedded FluxUI editor both offer **Back to inventory**. [Client evidence](CLIENT_EVIDENCE.md#12-december-2026-stockpile-card-prices-and-return-navigation)

## 12 December 2026 Account Stockpile targets and checkout

Account Inventory and FluxUI Restock open the same compact Stockpile editor. Item cards show observed account stock and targets. Each card owns its purchase, transfer, settings and history. The purchase action verifies its original quote and uses the existing native owner. The crafting planner retains exact variant routing and protects shared reserves. [Client evidence](CLIENT_EVIDENCE.md#12-december-2026-account-stockpile-targets-and-checkout)

## 12 December 2026 Stockpile launcher and item drops

Stockpile registers its editor directly with Flux Account Inventory when the companion is ready. The editor accepts bag drops on the **Drop item** button or item field and retains the exact link. A mismatched variant or unreadable link leaves the cursor item and draft intact. Desktop regressions pass on Lua 5.1.5 and 5.4.6. The user verified the launcher and bag drop in Forever. [Client evidence](CLIENT_EVIDENCE.md#12-december-2026-stockpile-launcher-and-item-drops)

## 12 December 2026 Stockpile cells and manual shopping

The Stockpile editor reuses FluxUI Restock cells for its item picker. The add cell accepts drag and drop and also opens the typed item field. Stockpile and crafting use separate auction shopping views. A player can queue one Stockpile item or scan all eligible shortages, then review one row or the whole list. Every purchase keeps its own confirmation. Account crafting applies the matching Stockpile policy and one shared reserve across eligible sources. Flowcraft can estimate unpriced owned stock at the configured cap while retaining recorded costs. Desktop fixtures cover these paths. Native interaction and controller hardware acceptance remain pending.

## 12 December 2026 Logistics actions in the expanded mailbox

The expanded mailbox can present accepted FluxLogistics work for the current character through the optional Account Inventory bridge. It lists up to eight order actions and keeps them available after the temporary Pending reminder expires. An existing tracked draft takes priority. Each explicit action uses the companion's shared order worker and checks the latest order, mailbox and draft evidence. The companion bridge and lifecycle are desktop-tested. Native acceptance remains pending.

## 12 December 2026 Tracked supply costs and Flowcraft settlement

The shared FluxUI ledger holds exact tracked order lots in transit under the parcel reference. A confirmed recipient pickup moves the lots to that character and an exact return restores the sender's basis. A verified recipient envelope can recover a send whose acknowledgment was lost when the saved source lots still match. Flowcraft retains the reagent link for historical pricing, reserves the approved quantity, and assigns the confirmed FIFO cost to its output after the matching carried movement. Desktop fixtures cover the tracked mail and craft legs separately. Native acceptance remains pending.

## 12 December 2026 Stockpile auction purchase and banker receipt

The desktop replay connects exact Stockpile approval and auction billing to the buyer's verified mailbox gain, Account Inventory routing, and the assigned banker's confirmed receipts. The banker retains the original 23 copper after collecting two partial attachments of the exact item. A second approval keeps a separate batch ID and becomes current after the first send without attaching items or scheduling a send. The second parcel attaches only when explicitly prepared. The Stockpile target and history reflect the first purchase and transfer. The replay passed on Lua 5.1.5 and 5.4.6. Native acceptance remains pending. [Client evidence](CLIENT_EVIDENCE.md#12-december-2026-stockpile-auction-purchase-and-banker-receipt)

## 12 December 2026 Exact Account Inventory stock requests

Pooled and single-character Account Inventory requests reserve and display the selected item variant. Click increments and quantity entry use the variant's available stock. Shipment authorization rechecks the live variant, and bank or mailbox pickups use matching carried observations. Existing item-ID requests remain available through their existing queue and callers, and their reservations continue to count against available stock. Native acceptance remains pending.

## 12 December 2026 Stockpile assigned destination

The Stockpile editor shows the configured owner even when no items have been observed or the owner's bags are full. The Assigned quantity counts matching bag, bank and Mail Storage stock on that character. An exact Account Inventory assignment takes precedence over a Stockpile policy or category. Transfer preparation continues to check recipient eligibility and available space. Desktop replays passed on Lua 5.1.5 and 5.4.6. Native acceptance remains pending.

## 12 December 2026 Stockpile merchant purchases

Stockpile policies can use the Auction House, the current merchant or either source. Existing policies keep Auction House sourcing. Category source defaults apply to new policies and an item can override them. The editor shows an exact live merchant action within the policy, budget and carried capacity. Managed merchant purchases use an explicit action through the shared vendor workflow, with no automatic checkout or auction substitution. Exact carried receipts record the paid cost and policy provenance. Native acceptance remains pending.

## 12 December 2026 Stockpile in Account Inventory

Account Inventory can host the FluxLogistics Stockpile policy editor. The companion action passes the item, host and release callback to the same editor used by `/fluxstockpile` and the Flowcraft shortcut. Opening from a standalone route returns Account Inventory to its item view. Inventory, queue and policy changes refresh the editor only while it is visible or when it next appears.

## 12 December 2026 Local vendor acquisition costs

Local vendor acquisitions preserve the exact approved item and verified total copper in FluxUI’s cost ledger. The existing carried observation confirms the quantity and variant. A shared purchase has one receipt across jobs. Direct Stockpile vendor sourcing remains open.

## 12 December 2026 Stockpile category defaults editor

Stockpile categories expose direct default editing, including when empty. An explicit category price cap applies to new item policies. Item-specific overrides and existing policy values retain their own settings.

## 12 December 2026 Stockpile transfer preparation

Stockpile Prepare transfer opens FluxUI’s verified carried-stock preview for the selected item. Approval creates the existing Pending transfer batch and preserves the usual route, quantity, postage, cost and confirmation checks.

## 12 December 2026 Stockpile purchase receipt provenance

Stockpile forwards the approved policy revision to FluxUI’s checkout from the accepted purchase job. FluxUI records it only on a confirmed acquisition. History displays the provenance alongside older and manual purchases.

## 12 December 2026 Stockpile categories and purchasing character

Stockpile lists saved policies by FluxUI storage category and can assign each policy to a verified reachable purchasing character. The revisioned policy retains the same character key from menu selection through checkout. Category defaults still apply to newly created policies.

## 12 December 2026 Stockpile purchase and transfer history

Stockpile History reads qualified purchase, Warband and confirmed tracked-mail records from FluxUI through GetStockpileHistory. It uses existing history retention. Older mail with an unresolved owner is omitted.

## 12 December 2026 Stockpile crafting commitments

Stockpile displays committed crafting quantities within total reservations. The projection uses existing queue and order holds and leaves availability, targets and budgets on their existing paths. Generic shipments without verified craft linkage remain in the general reserved count.

## 12 December 2026 Stockpile transferable carried quantity

Stockpile displays eligible transfer units from current bags using the FluxUI transfer preview’s stack and protection checks. Offline stock is outside this count. The transfer preview continues to own recipient and parcel validation.

## 12 December 2026 Stockpile incoming and paid receipt counts

The Stockpile display separates physical and reserved stock, Mail Storage, ordinary mail, paid purchases, tracked shipments and pending acquisitions. It uses the shared receipt matcher to count the uncovered portion of current confirmed purchases.

## 12 December 2026 Stockpile market reference and current offers

Stockpile can select a market reference source per item or inherit it from category defaults. An explicit provider does not fall back. The purchase preview uses current auction depth.

## 12 December 2026 Stockpile historical price and budget scope

Stockpile historical price uses costs from the displayed stock scope. Its budget also accounts for confirmed outgoing shipments to reachable stock owners. The UI lists lifetime purchases separately.

## 12 December 2026 Flowcraft material stockpile tooltip

Hover a stockpiled material in the Flowcraft workbench to see observed stock, eligibility, market and historical cost, and the recorded location. Ctrl-right-click opens the item policy. Exact variant qualification prevents sharing the policy with an unrelated item variant.

## 12 December 2026 Flowcraft remaining cash estimate

The local queue and accepted workbench show remaining cash from the accepted purchase prices and current acquisition quantities. Ready stock reduces the amount, and an unpriced outstanding purchase stays unknown. The display leaves accepted purchase limits intact.

## 12 December 2026 Flowcraft queue tooltip cost basis

The queue tooltip applies the cost basis for local jobs only. Grouped local jobs share historical coverage and mixed-character groups use the costs recorded by their owners. No accepted quote or purchase limit is rewritten.

## 12 December 2026 Flowcraft displayed cost basis

The Flowcraft workbench applies the selected display cost to the average-yield material cost and profit. Accepted job forecasts and spending limits remain intact when changing the display.

## 12 December 2026 Aggregate character request badges

The selected-character Account Inventory aggregate combines ordinary requests across sources and edits the same saved quantities. Physical and filtered views keep their source scope. Native acceptance remains pending.


## 12 December 2026 Account Inventory request badges

Ordinary item requests created while viewing a specific character are visible and editable in All characters. The unified stock badge and pooled decrement use the same order quantities. Native acceptance remains pending.

## 12 December 2026 shared Mail Storage expiry

The companion tests read the FluxUI storage projection. Offline browsing excludes expired and relay-only parcels while retaining their observations. An open idle mailbox has one expiry wake, performs no periodic scans and cancels that wake on close. Unrelated or failed item data leaves it in place. All 96 desktop suites passed on Lua 5.1. Retail, Forever, Mists Classic, Anniversary and Era archives passed simulated loads. Live timing remains pending.


## 11 December 2026 managed storage pickup cost

The desktop fixtures verify automatic managed pickup, delayed inventory proof, exact and ordinary cost lots, and replay rejection. Native interactions and complete relay custody remain open.

## 11 December 2026 Stock request reminder

The order and inventory fixtures verify one shared stock-request deadline, preservation of open quantities after expiry, and display when the stock has only a transit row. Native Pending and mailbox views remain open.

## 11 December 2026 Stockpile purchase budgets

The exact-listing checkout and Stockpile fixtures cover an existing queued commitment, partial confirmation, receipt replay, cancellation and consumed stock. Native checkout and purchase receipt timing remain open.

## 11 December 2026 stale character removal

Cached character removal is available through FluxUI and the installed provider's public deletion action. Open requests, active shipments, and Stockpile destinations can block the removal. Completed and accepted order records stay in the Logistics store. Native deletion and provider handoff remain open.

## 11 December 2026 Account Inventory character details

Account Inventory now shows selected character details, including observed professions from the optional catalog. The profile uses the existing actor identity mapping and read-only profession records. Native character-switch and controller acceptance remain open.

## 11 December 2026 legacy auction sale cost review

The legacy seller invoice can now back a player-confirmed exact identity debit. Unqualified or indistinguishable invoices stay unresolved. Native invoice and controller review remain open.

## 11 December 2026 profession and reagent storage rules

Storage rules support qualified native reagent types and observed profession associations across the account's same-interface catalogs. The optional catalog bridge supplies classification to the FluxUI storage owner. Native saved-catalog reload and menu checks remain open.


## 11 December 2026 accepted bank offer protection

Accepted bank offer and grouped withdrawal protection is implemented. Both order projection and action validation apply the relevant Stockpile permission. Native bank scenarios remain open.


## 11 December 2026 Stockpile bank restock limits

Stockpile permission and reserve are active for the ordinary bank mover, including tier selection and linked auction follow-up quantities. Accepted offer protection is covered above. Native validation remains open.


## 11 December 2026 Stockpile disenchant protection

Stockpile disenchant protection and its independent user exception are implemented. The paired desktop cases exercise the policy, reserve floor, direct action, overlay, and junk restoration. The separate disenchant cost receipt and native acceptance remain open.


## 11 December 2026 personal salvage cost debits

The personal professions single-cast salvage disposition is implemented and desktop-tested. Native receipt ordering, the separate bag-overlay disenchant owner, and cost allocation among salvage outputs remain open.


## 11 December 2026 crafted output and sold lot basis

Desktop cases cover resource returns, fixed-input Classic casting, disputed consumption, source-generation changes, duplicate operations, and exact sold rows. Native result timing and name-only legacy sale reconciliation remain open.

## 11 December 2026 manual acquisition cost

Desktop UI and ledger fixtures cover manual quantity and copper entry, zero-cost stock, stale evidence, and a recorded correction. Flowcraft uses one coverage allowance across qualified aliases, and Stockpile replacement estimates require enough exact cached depth. Native dialogs and tooltip rendering remain pending.

## 11 December 2026 mail cost custody

The paired desktop fixture covers ordinary parcel cost custody, exact receipt and return, and display of received lots in the existing Flowcraft graph. Native receipt attribution, crafting consumption, and fallback recovery for unresolved parcels remain pending.

## 11 December 2026 account inventory and storage

| Area | Source and desktop scope | Remaining verification |
| --- | --- | --- |
| Account Inventory and Mail Storage | Owner facade, role overlays, portable storage modules and migration bridge load through the paired manifests. Existing parcel, relay, packing and inbox fixtures read the FluxUI files. | Retail and Forever migration with copied settings, reload, Baganator entry points, COD and returned parcels. |
| Stockpile | Desktop fixtures cover fixed and relative thresholds, incoming coverage, bounded commodity depth, exact listing identity through checkout, budget, bag space and scan cancellation. | Native commodity and indivisible listing purchases, mailbox receipts and complete banker routing. |
| Flowcraft | Four display bases recalculate estimates without replacing the accepted plan. The fixture checks known, partial and zero-cash results. | Verify real acquired cost through vendor, tracked mail and confirmed crafting across clients. |
| Packaging | The maintained Lua 5.1 suite and packaged-loader fixtures exercised Retail, Forever, Mists, Anniversary and Era. | No new Wrath qualification or native acceptance. |

[Ownership, migration and compatibility](INTEGRATION.md#account-inventory-and-stockpile-upgrade)


## Bag-limited crafting and restock

11 December 2026. A fixed-yield Forever intermediate stopped by a profession change can recover from a matching output increase and exact debits for every reagent from the same carried inventory source. The saved Free Action Potion regression credits one Blackmouth Oil, keeps the remaining order, and checks that confirmed consumption opens the next mailbox wave. Linked Mail Storage craft pickups use that same capacity planner and the mailbox free-slot setting. Live continuation is pending.

The 5 December 2026 update plans each stage from carried stacks, accepted recipe dependencies, vendor quantities and paid mail. The planner tests output room before each cast and counts verified reagent slots as they empty. A carried craft can precede intake when it creates room for a larger final batch. Pending uses the result to size merchant purchases, whole mail attachments, and Auction House offers. The explicit Shopping List still covers the full queue.

The Lua fixtures cover one, eight and 59 free slots, a 100-potion batch from an eight-slot starting state, replanning after the craft, and rejection of a stale purchase after bag space changes. Live client acceptance remains pending.

## Pending profession and Auction House steps

3 December 2026. FluxUI's shared pending reminder uses the open profession's crafting position for FluxLogistics steps, including material searches and character handoffs. **Find at Auction House** checks the queued shortage and fills the item name in the native Buy or Browse pane. Open an auctioneer first and use Search in that pane. The existing Shopping List remains available for planning and purchases.

The material and character handoff fixtures passed. Runtime files match Retail, Forever, Classic progression, Era and Anniversary. Native layout, Auction House interaction, logout and taint checks are pending. [Client evidence](../../_FluxUI/docs/CLIENT_VALIDATION.md#restock-and-logistics-pending-actions)

## Current status

Audit of the `0.2.248-dev` working tree on 2 December 2026. The Git base is `5b3f87a` with pre-existing local changes and new modules. The original fresh-start brief describes the local crafting workflow. The November requirements and later backlog add Retail and account logistics while keeping the local planner scoped to one character. [Requirements](REQUIREMENTS.md) · [Later milestones](BACKLOG.md)

The local Flowcraft workflow is implemented from recipe selection through material planning, acceptance, procurement and craft receipts. Earlier Forever sessions show a completed same-profession potion chain with vendor and auction purchases and a completed Tailoring → Alchemy → Tailoring bag order. The current build still needs native qualification by workflow and client. Account inventory, on-demand production and tracked deliveries have loaded entry points. Sustained account restock remains future work.

| Requirements | Loaded implementation | Remaining acceptance or scope |
| --- | --- | --- |
| REQ-01 | `Init.lua` copies the legacy account and character roots when the new roots are absent. Both manifests retain the legacy names. | Confirm upgrade and rollback on a copied player save. The integration doc retains the restore instructions. |
| REQ-02 | `Target.lua`, both TOCs and `Package.ps1` qualify five release flavors. Retail recognizes 12.1.5 and 12.1.7 and uses the native Recipes page. | Complete live layout, craft, native-only handoff and controller checks for applicable clients and builds. The source loader exercises two exact historical Wrath builds through the Classic adapter. Wrath Anniversary still needs a qualified release target and a compatible FluxUI dependency. |
| REQ-03–04 | `AdaptersInventory.lua`, `Catalog.lua` and `NetworkInventory.lua` read the required FluxUI facade. Readiness, observation generations and count reliability flow into planning and action checks. | Repeat live handover with built-in inventory and Syndicator during open crafting and procurement. |
| REQ-05–06, 27 | `UI.lua`, `Graph.lua`, `RecipeList.lua` and `RecipeProfit.lua` wire the embedded Forever view, source cards, native filter, groups, notes, cooldowns and remembered sizing. | Verify current layouts, long names, native input/focus and custom controller reachability. |
| REQ-07–08 | `Catalog.lua`, `Clients.lua` and `Book.lua` keep owned recipe identities and memory across professions. Transient or foreign books cannot erase owned recipes. The book and planner expose undiscovered profession prompts. | Recipe discovery depends on an eligible owned observation. Where authoritative removal is unavailable, stored observations need a fresh scan. |
| REQ-09–12 | `Planner.lua`, `Comparison.lua` and `Graph.lua` project integer make, buy, mixed and carried routes from the same plan. Alternatives, explicit choices, bounded search and cycle handling are wired. | Finish native mixed-depth procurement. Shared cooldown limits rely on qualified evidence. |
| REQ-13–14 | `Queue.lua` and `Logistics.lua` validate plan revisions and exact accepted work, reserve inputs, keep receipts and support additional output, stock targets and delivery. | Verify replacement and reservation behavior after real partial craft and procurement receipts on each applicable client. |
| REQ-15–16 | `Clients.lua`, `Execution.lua`, `Enchanting.lua` and `CraftBatchNative.lua` resolve live recipes and gate actions and progress on exact context. Retail prepares native Create. Classic supports separate CraftFrame and targeting paths. | Recheck interruptions, unresolved outcomes and exact native dispatch in the game client. |
| REQ-17–20 | `Pricing.lua`, `AdaptersAuctionator.lua` and `RecipeProfit.lua` implement full input value, additional spending, estimates, quantity-weighted and variant-qualified quotes, and the specified 5% sale estimate. | Verify live provider and variant cases. Auction receipts can report a sale payout. End-to-end realized manufacturing profit remains outside the current estimate UI. |
| REQ-21–22 | The test runner, package fixture and client ledger record verification at the relevant build and environment. | Complete the native gaps below. Historical results cover the versions and scenarios that were exercised. |
| REQ-23–24, 28 | `Logistics.lua` registers the versioned FluxUI planner with shared coverage, reservations, target rules and temporary acquisition rows. FluxUI owns activity mode, preset and counting policy. | Verify current owner surfaces, live bank withdrawals and provider handover. |
| REQ-25–26 | Superseded by Flowcraft's own estimates and graph. The old `AuctionatorDisplay.lua` remains in the comparison fixture and is absent from both manifests. | The embedded replacement is covered by REQ-17–20 and REQ-27. |
| REQ-29–30, 33–34 | `UI.lua`, `Logistics.lua`, `Procurement.lua` and `ProcurementVendor.lua` wire Shopping, per-material and grouped quotes, observed depth, bank and vendor acquisition, and bag receipt credit. | Verify current live mixed-price buys, grouped receipts, partial Create and vendor timing. |
| REQ-31–32 | `ClassicProfessions.lua` and the Classic view modules supply the movable shared shell, learned profession tabs, linked books, grouped list, filters, favorites and tracked recipes. | Verify click, switch, close, tracker and controller interactions on MoP Classic, TBC Anniversary and Classic Era/SoD. |
| REQ-35 | `NetworkInventory.lua`, `NetworkRecipes.lua`, `NetworkCrafting.lua`, `NetworkOrders.lua` and `NetworkUI.lua` expose account stock, recorded recipes, priorities, cooldowns, assigned work and procurement. | Verify an end-to-end live route across characters and inventory providers. Full route economics and recurring policies remain in the backlog. |
| REQ-36 | `CraftOutput*.lua`, `Catalog.lua` and `Graph.lua` separate guaranteed, possible and observed yield and retain evidence by recipe, item variant, crafter and build. | Recheck exact live results and specialization refresh. Unsupported recipes, unqualified variants and unknown bonuses retain their native or evidence-limited paths. |

### Additional loaded behavior

- **Auction sale summaries.** `AuctionSales.lua` batches notices for 60 seconds and updates matching totals with seller invoice evidence. `auction_sales_test.lua` exercises both full and partial stacks. Live delivery and invoice timing remain open. [Auction sale evidence](CLIENT_EVIDENCE.md#auction-sale-chat)
- **Account stock and mail.** `NetworkFollowup.lua` and `NetworkOrders.lua` track staged, sent, delivered and unresolved work. They support exact attachment handling and compatible material batches through FluxUI. [Account milestone status](BACKLOG.md)
- **Mailbox storage.** `MailStorage.lua` tracks account parcels and expiration, `MailStorageTransfer.lua` assembles renewals, and `MailStorageUI.lua` provides the bank grid. The 100-parcel desktop fixture bounds a cold scan to four parcels per slice. Twenty consecutive inbox events produce one 100-header pass with zero attachment rereads. Idle mailboxes perform zero inbox scans. Live checks are pending for deposit, pickup, interrupted renewal, crafting delivery, ordinary mail alongside storage, controller navigation and frame time. [Client evidence](CLIENT_EVIDENCE.md#mailbox-storage)
- **Input and language.** Flowcraft settings use in-context controls and saved preferences. The load fixture expects no separate Blizzard Settings category. Addon-owned text uses the English catalog, with client-localized labels where available. Custom controller input, complete translations and localized layout still need qualification.
- **Earlier brief acceptance.** Local craft plans exclude unqualified alt stock. Account requests use their own eligible routing path. The workbench detects Skillet, Skillet-Classic and Advanced Trade Skill Window and offers a manual Flowcraft entry. Live coexistence and layout still need qualification. The current requirements specify embedded estimates and a 5% modeled cut. [Requirements](REQUIREMENTS.md)

### Current desktop and package checks

- Lua 5.1.5 parsed every production and fixture Lua file through `Tools/Test.ps1`. All 81 addon suites and the separate catalog adapter fixture passed. The source and test hashes held steady during the final run.
- The standalone scale fixture passed on Lua 5.4.6. It exercised 1,636 learned recipes, a 121-card plan and a 2,500-job history. A modeled 30-minute idle sequence with 360 notifications triggered zero draft rebuilds and zero graph paints. The fixture uses Lua's `utf8` library and needs Lua 5.3 or later.
- Five archives were built in a temporary directory. Each contained its TOC and 70 declared Lua files. All five passed the packaged client-gate and simulated-load fixture.

### FluxUI integration checks

The addon suite passed its installed-owner integration fixture. Eleven of twelve separate FluxUI fixtures passed, covering policy, the membership UI, junk protection, auction stacks, temporary auction rows, auction depth, vendor dispatch and tracked mail. The owner follow-up fixture failed at its secure-click exact-conversion assertion. That check remains open.

### Native acceptance

This audit used source, desktop fixtures and existing client observations. The recorded Forever craft, procurement and input observations and the logged Era tool checks are scoped to their observed versions. Native acceptance of the current build remains open for Retail Create, Classic craft lifecycle, controller input, bank withdrawals, newer purchase and recovery paths, and an account request through final delivery. [Client evidence](CLIENT_EVIDENCE.md)

## Character-specific craft output

Account crafting tests compare a preferred route that needs an unpriced purchase with a specialist who can complete the chain from shared stock. The preview and account order both use the fully stocked route where it is available. Tests cover nested alternatives, known quotes, and release of stock reserved by rejected routes. Optional alternatives have a separate search budget so the chosen route and the next requirement retain their normal limits.

Account crafting tests also reuse a guaranteed intermediate surplus across two branches of the same queue. They check the combined delivery, separate displayed requirements and release of tentative allocations from a cyclic branch. A queued intermediate can draw on carried items and craft the remainder. When two different recipes supply the same item, the queue can use both supported recipes for the planned casts.

The recipe catalog stores the native range, the crafter's guaranteed minimum and any verified upper limit. It updates saved specializations for the current character after relevant spell, quest and trait changes. The stock icon and tooltip use the same resolver as Flowcraft and Account stock. Queue validation checks the current recipe's output before submission. Profit and material requirements use the minimum, following Auctionator's installed Retail and Classic price calculations. The installed Skillet reference uses the recipe range midpoint for its generic quantity and supports manual adjustments.

The Season of Discovery fixtures cover Mixology and Master of Transmutation, including generic consumable items and Ahn'Qiraj flasks. Other fixtures cover Burning Crusade spellbook specializations, Forever Master Chef, modern Multicraft with the active reagent allocation and bonus quantities with no published cap. Retail's Flowcraft overlay uses the selected native recipe and shows verified per-craft output for native-only item previews. See [craft output source evidence](CLIENT_EVIDENCE.md#character-specific-craft-output) for scope and remaining in-game verification.

The quality preview fixture changes the live native outcome, displays its exact hyperlink, prices the guaranteed amount and clears the previous link when the transaction closes. It exercises missing allocations, inexact quotes and a predicted tier with no guaranteed quality. The existing native and Account stock paths retain their ownership and context checks.

Claimed Retail order fixtures cover the exact order, spell, selected quality and Concentration context. Missing order links leave the quantity display available. The linkless transmutation fixtures cover all five original recipe eras, Alchemy opener ranks, recipe and output mismatches, alternate Living Steel recipes and shared outputs from Mining and Jewelcrafting.

The queue hover uses the current character's verified recipe yield and the remaining casts for the finished item. Intermediate casts stay in cast progress. The tooltip flags a difference from the accepted plan and shows an alt's last recorded per-craft yield when available.

Native, Flowcraft and Account stock output tooltips list the last matching main output and captured supplemental items or currency. First-craft rewards have their own label. The receipt test covers both arrival orders, operation-ID isolation, duplicate packets and two identical immediate crafts. Receipt updates leave the planning catalog revision intact.

Personal rank history matches the selected recipe, typed rank and exact item link. The fixtures cover a shared item ID across ranks, different modifiers at one rank, late byproducts and native batches with one or several exact variants. The salvage fixtures cover a native result icon without a stock tooltip, the exact selected input, the learned Retail refinement and Hearty Cooking recipes, and the five-input Classic bag actions.

Recipe-priority tooltips show guaranteed output and verified active or inactive mastery. An alt's specialization is labeled as last recorded. When manual priority and readiness are equal, comparable recipes prefer fewer casts and a stronger guaranteed yield. A verified specialization can break a further tie when the tied crafters have comparable evidence. Saved reagent-specific Multicraft chances remain informational.

A matched single-craft receipt adds a separate observed quantity to Native Professions, Flowcraft and Account stock. The desktop fixture tests player and recipe identity, modern quality variants, legacy chat, deduplication, interruptions, batches and foreign books. Prices and planning guarantees come from the recipe profile and remain independent of the recorded receipt.

Retail's native claimed order uses the local crafter's order operation. The order and customer views stay separate from personal observations. Personal salvage samples use the selected input and retain grouped item and currency receipts. The Retail archive includes the workbench, guaranteed-yield queue, and native Create handoff. A recipe with an unknown Multicraft maximum uses one execution at a time and waits for Blizzard's main result and a matching bag count. Quality-dependent Account stock requests use the established native confirmation. Live acceptance is pending.

Classic output rules use the profession skill line while catalog and queue IDs continue to use the original identity. The SoD regression replays the saved Artisan Alchemy record for Flask of Ancient Knowledge. With Mixology active, the recipe shows `2–5` per cast, and Flowcraft charts and queued orders use two guaranteed flasks per cast.

## Account inventory and enchant follow-up

**All Characters** opens from the bag header. **Account stock** searches eligible holdings and can split a request across characters, starting with the smallest holdings. Baganator exposes Account stock in its character picker. These views read the current FluxUI inventory provider and report stock location and freshness. FluxUI's pending button shows the next pickup or delivery step. The Blizzard UI source mirror is a development reference.

Flowcraft uses recorded recipes to discover alternate crafters. Crafter ordering considers direct reagent coverage, output yield and cooldown. Account stock excludes expired or unverified shipments.

Build 0.2.136-dev adds an item and craft filter, an account-wide tradeskill list, and a saved priority number for each character. The craft preview shows recorded materials, intermediate crafts, and estimated purchase costs. Eligible account materials take priority for account craft orders in the Flowcraft queue. The Retail companion records the request and hands off to Blizzard's recipe window for crafting, with a carried-output check and explicit completion. Retail material purchasing still uses the player's normal vendor or Auction House workflow. [Retail professions API](https://raw.githubusercontent.com/Gethe/wow-ui-source/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/TradeSkillUIDocumentation.lua) [Forever professions API](https://raw.githubusercontent.com/Gethe/wow-ui-source/forever/Interface/AddOns/Blizzard_APIDocumentationGenerated/TradeSkillUIDocumentation.lua)

Requests retain source and recipient across logins. The assigned source can add an exact local Flowcraft order or prepare its native mail recipient. A linked material request is checked against the live crafting shortage, whose progress continues to depend on observed stock.

The live Forever check confirmed that Process applied an enchant and reduced the queue on 0.2.80-dev. The user also confirmed the ready Enchant reminder in 0.2.81-dev. In 0.2.82-dev, Enchant starts Blizzard's targeting cursor when no target is selected, including when started from the FluxUI reminder.

The 0.2.84-dev account views introduced item grids. The active Blizzard bag exposes All Characters without Baganator. Baganator's character picker can open the exact selected character's recipe view. The selected-provider directory folds proven historical Forever aliases without merging separate worlds.

Reagent planning compares known yields, cooldowns, eligible stock and transfers. A Flowcraft requirement can show linked request status or suggest recorded stock on a qualified character. The pending button distinguishes the local sender or recipient's task from an instruction to switch characters.

At an open mailbox, FluxLogistics prepares eligible whole stacks and sends the draft after verifying the recipient and attachments. Blizzard's acknowledgement advances the request to Sent and routes the pending reminder to the recipient.

FluxUI's built-in tracker resolves Forever's native full recipient names to one account profile. The companion restock display reads unobserved Network deliveries separately from observed inbox stock and its existing item-based mail collection targets.

Mailbox updates reconcile exact tracked envelopes before preparing outgoing mail. A parcel observed on the recipient can recover a missed send acknowledgement, and normal receipt still requires verified inventory evidence.

Auto-send revisits the active sender's eligible work while the mailbox is open when carried stock or the native send form becomes ready. Before submission, FluxUI verifies the exact attachment against the original stack using live carried slots, including clients that keep the original stack locked in its bag slot. A short series of retries handles native mail readiness delays. The pending Send mail action stays on the mailbox during those delays. A saved stage can resume when the original unchanged stack is verified in the sender's bags. Submitted drafts advance on a matching acknowledgement.

FluxLogistics automatically collects verified incoming deliveries while the mailbox is open. The sender's parcel reference, recipient, attachment and live carried increase settle the request and refresh FluxUI's pending button. Native attachment clicks and the Inbox autoloot shortcut share the same receipt checks. Tracked deliveries keep their receipt history.

A confirmed send completes the sender's leg. The pending button shows a 30-second character handoff when the next step belongs to another character. Clicking it revalidates the target, current action and deadline, then opens Blizzard's Game Menu. Choose its Log Out button and select the named character. Pickup and return work stays in the shared request.

Source requests point to the character bank, mailbox, Warband bank or carried bags. The pending button asks for the remaining quantity from storage first. After a live carried count confirms the materials, the existing exact-stack mail procedure can run. Clients that report a dedicated reagent slot include it in carried counts and send verification.

Shift-click an item in Baganator's cached alt backpack or character bank to request a quantity. The quantity picker derives Max from that character and location and checks it again when submitting. The fallback All Characters has a compact roster and an adjoining inventory pane with Bags, Bank and Mail views. It uses the selected inventory provider and shows Warband on clients that report it.

Baganator's backpack toolbar opens a compact Mail view for the character shown in that backpack. It follows character changes and closes with its host. The standalone roster highlights the selected character, reveals off-page selections, and positions the roster and stock panes together beside the bag when screen space allows.

## Client performance audit, 29 November 2026

Build 0.2.72-dev scopes player cast and conversion listeners to the work they handle, skips crafting recovery when there is no unresolved craft, and skips catalog removal scans when there are no recorded removals. Live queue operations reuse ordered job indexes. The saved journals are reindexed when job membership or order changes. Unrelated item loads bypass the workbench, while requested item names and exact output prices still refresh.

| Desktop replay | Before | After |
| --- | ---: | ---: |
| Receipt enumeration calls across 24 bag and mail pulses with 2,500 closed jobs | 60,024 | 0 |
| Flowcraft drafts and graph paints for 12 unrelated item loads | 12 each | 0 each |
| Craft recovery callbacks across 240 background event batches with 3,000 closed jobs | 240 | 0 |
| Foreign cast events delivered to the craft handler in the unit-filter fixture | 4,800 | 0 |
| Timed invoice comparisons for 50 seller invoices and 100 pending sales | 5,000 | 50 |

All 37 desktop suites passed. The five release manifests loaded in the Lua 5.1 and 5.4 fixtures. The installed Forever 1.60.1.71139 client reported zero FluxLogistics ticks above 1 ms and zero above 5 ms in each 30-second idle sample, before and after reloading to 0.2.72-dev. Both samples ran in the background with addon windows closed. Live profiling for Retail, MoP Classic, Anniversary and Era was unavailable because those clients had no active game session.

## Desktop evidence

Run the `Tests/*_test.lua` scripts with Lua from the addon root. Run `lua FluxCraft/Tests/AdaptersCatalog.lua` for the catalog and inventory fixture. The restock integration fixture expects the owner source in sibling `_FluxUI`, or the absolute path to `FluxRestockPolicy.lua` as its first argument. The declared owner interface is documented in [integration and rollback](INTEGRATION.md).

The 0.2.48-dev release runs 16 Lua suites, 20 production module syntax checks and four per-package TOC load fixtures. The paired FluxUI fixtures cover shared shopping rows, tier coverage across alternative SKUs, bank and vendor buttons, auction orders, merchant lifecycle, inbox recovery, the Restock tab purchase button and the follow-up Craft button. The installed owner fixtures also cover quantity-depth scans, exact listing approvals and temporary auction targets. Desktop replays through the installed Forever Auctionator 349 source exercise the ordinary recipe output quote, the Shopping tab and the separate recipe, queue and per-material search quantities.

`lua Tests/scale_profile.lua` exercises 1,636 generated learned recipes across two professions. The 22-row viewport reused 22 profit labels and evaluated at most one plan per callback. During a 200-refresh burst with unchanged input it scheduled one callback and reused its prices. A 121-card production plan used 20 visible cards or fewer across three viewport sizes. The desktop fixture also exercised a long Danish label, locked-row geometry and narrow fallback. The game client still needs the corresponding scale and visual checks.

`lua Tests/observed_catalog.lua <FluxLogistics account SavedVariables path>` reads an exported Forever catalogue and reports aggregate checks. The latest 21 November capture contained 145 qualified item recipes across four observed character/profession buckets. With seeded materials, 134 produced exact one-craft plans and 11 were excluded by stored constraints. The planner and queue verified seven cross-profession and ten same-profession producer chains with fixture prices. The same recorded data exercised recipe organization and the From my bags, Best picks and Sell or craft shortlist modes. A paired replay with the native Auctionator cache resolved an estimated profit for 136 recipes. Nine output items lacked a cached AH price. These checks ran on the desktop.

An additional desktop scenario ran production planning, queue and execution on observed Forever recipes 3171 and 3852. It used scripted profession readiness and bag events for the Alchemy prerequisite and Tailoring consumer. The queue waited for the requested profession, required a separate Process action, reserved the confirmed intermediate, ignored pre-craft and duplicate result events, and completed after the final carried output arrived. The player has yet to run that full chain in game.

| Requirements | Implementation | Desktop evidence |
| --- | --- | --- |
| REQ-01–04 | Client gates, SavedVariables, one FluxUI inventory facade | TOC load fixture, catalog/backend fixture, per-flavor archive inspection |
| REQ-05–06, 27 | Compact native recipe list on Forever with signed profit, recommendations in its Filter menu, and notes and groups in its recipe context menu. Two rows below the graph group Queue All and Queue, Create All and Create, and quantity controls. The queue opens in place with its own count column. Process, Clear and Shopping List are at the bottom. | Workbench fixtures verify exact-rank native navigation, recycled recipe menus, groups and notes, layout, complete planned output, cooldowns, stable price presentation, queue controls and resizing. |
| REQ-07–09, 15–16 | Versioned catalog, exact craft adapter, direct Craft and Craft All, queue process and recovery | Client, catalog and execution fixtures cover exact recipe and reagent choice, entered quantity, stale sessions and same-item foreign results. The queue checks carried stock and other jobs' reservations again at the craft click. Process can advance past a completed selection or find ready work in the open profession when no job is selected, while retaining review gates for interrupted work. |
| REQ-10–14, 17–20 | Planner, alternatives and economics, quantity-aware reservations, queue | Fixtures cover missing prices, exact output variants, batches, cash and value objectives, explicit market provider selection, sale quantity and surplus, and unchanged accepted estimates. The output card divides material value by the planned guaranteed output. Stock targets count guaranteed unallocated output and keep the covered item visible. Explicit Buy or pinned Make still plans its selected route when the broader comparison exceeds the item observation limit. Queue All chooses the qualified reagent combination with the highest carried capacity. |
| REQ-23–24, 28 | Shared owner policy, prospective coverage, temporary vendor and bank Restock targets | Cross-addon fixtures cover accepted quantities, alternate bank stock, Count Bank changes during partial withdrawal, separate job reservations, manual bag gains, and receipt confirmation after merchant close. Vendor reopening can resume work after a failure without replaying an unresolved purchase. |
| REQ-29 | Automatic merchant buys and an Auction House Shopping List shared by FluxUI Restock, the queue and the current craft. The recipe header and Shopping List have separate **Auctionator** buttons. Bank, vendor and auction actions recheck a stock target before moving or buying units. | Workbench fixtures verify that a stale draft cannot be accepted and the quote is prepared for the new job even if an older job needs the same item. Acceptance submits zero purchases. Owner integration fixtures cover pending mail, target reductions, late bag gains, whole merchant bundles, quantities after receipts and one legacy stack per click. |

The master acceptance examples are exercised in `Tests/comparison_test.lua` for the 30g, 40g and 20g bolt routes, and in `Tests/milestone1_planner_test.lua` for the one-unit and eleven-unit reversal, the 8g/4g and 14g/0g valuation routes, the 40g/40% comparison, and the 30g/50% net profit result. `Tests/planner_test.lua` covers excess yield and shared stock. The FluxUI `tests/flux_logistics_restock_policy.lua` fixture verifies the 40-target, 12-bag, 8-incoming and 10-reserved example on the vendor, Auction House and bank paths and confirms that repeated requests do not create another job.

| Master §19 | Verification |
| --- | --- |
| 1–2 | `ui_reagents_test`, `workspace_test`, `resize_test`, `recipe_density_test`, and the retained reference mapping in [Integration](INTEGRATION.md#references). Native workflow and visual gaps are listed below. |
| 3–4 | `AdaptersCatalog`, `clients_test`, `execution_test`, and `observed_catalog` verify the provider boundary, current actor and observed chains. The Forever journal confirms a Tailoring → Alchemy → Tailoring order with exact recipe and bag results in three native sessions. |
| 5–14 | `comparison_test`, `milestone1_planner_test`, `planner_test`, `queue_test` and `recipe_profit_test` cover the numeric routes, alternatives, reservation and valuation rules, market availability and bounded search. The client pins record shared cooldown metadata limitations. |
| 15–17 | `AdaptersCatalog`, `book_test`, `clients_test`, `execution_test` and `queue_test` cover authoritative loss, readied profession sessions, exact execution, duplicate and interrupted results, and persistence. Forever has confirmed live casts and carried output for both the potion and cross-profession bag orders. |
| 18–19 | FluxUI's policy fixture and `logistics_test` exercise owner-controlled modes, target and coverage arithmetic, old inbox collection and repeated acquisition events. The Forever potion job confirms both merchant and Auction House receipts. A player-operated 0.2.34-dev price scan updated the plan. Native bank withdrawal and purchases under the new quantity-priced plan remain pending. |
| 20 | `target_load_test` and the four archive checks verify load and target gates. `scale_profile` exercises large catalogs, localized labels and geometry on the desktop. Current native display and input gaps are listed below. |

## Native qualification

| Client | Implementation path | Native tests |
| --- | --- | --- |
| Forever 1.60.1.71037 | Embedded native CraftingPage, native transitions and exact Create path. Active gamepad interface returns to the native page and native navigation. | An earlier Wool Bandage job completed with Syndicator. The 23:30 save confirms Free Action Potion job 5 with built-in inventory and four settled procurement requirements. The 23:44 save confirms Woolen Reagent Bag job 14 completed across three native profession sessions with its purchases collected. The player ran **Check prices** in 0.2.34-dev and confirmed that the graph and prices updated. Native bank withdrawals, controller checks and purchases under the new quantity-priced plan remain pending. |
| MoP Classic 5.5.4.70631 | Integrated Classic workbench and live Mists TradeSkillFrame row resolution. | Pending native spell-book switching, window restoration, exact Create, event identity, layout and procurement contexts. |
| Anniversary 2.5.6.70577 | Integrated Classic workbench and live TBC TradeSkillFrame row resolution. | Same checkpoints on the Anniversary executable. |
| Classic Era 1.15.9.70576 | Integrated Classic workbench and live Vanilla TradeSkillFrame row resolution. | Same checkpoints on the Era executable. |
| Retail 12.1.5 and 12.1.7 | Expanded local Recipes page, shared planner and per-character queue, native Create handoff and native-only preview. | Desktop load, exact recipe and native selection, queued result reconciliation, Orders and Specializations isolation, and controller-interface fallback passed. In-game placement, controller and physical Create checks are pending. |

Built-in directional navigation covers the native Forever page. The custom graph and Classic workbench have mouse/cursor controls with visible button highlighting, scroll, pan and zoom buttons, and native escape. Controller cursor reachability, UI scale and localized text layout await client checks. Addon-owned text uses English fallback.

No Witchcraft or UIForever session was available during desktop verification. Actual Forever saves now qualify the same-character production chain, merchant and Auction House receipts, and carried confirmation. The native switch control used for the saved cross-profession run is unobserved. Controlled interruption, bank withdrawal and provider handover still need a native run.

For procurement acceptance, queue an inexpensive crafting plan with a vendor and an auction material. Verify that the vendor and bank Restock buttons show the queued material until the bag receipt. Open the Auction House and confirm that **Shopping List** shows the outstanding amount. Verify the actual quote and that the resulting mail reduces the remaining buy quantity before collection. Use `/fluxlogistics status` for the provider, queue revision, most recent craft and last acquisition.

## Historical checkpoints

21 November 2026. Build 0.2.30-dev lets the current recipe use Shopping alongside an existing queue. Draft acceptance prepares the exact selected requirement through FluxUI. The saved Cerulean Dye ×5 plan exercised the installed merchant handler in a desktop replay. One `MERCHANT_SHOW` issued five Empty Vials for 18 copper, the simulated bag gain confirmed the receipt and four `MERCHANT_UPDATE` events issued no duplicate. Its ten Frilled Lichen remained an auction requirement. The earlier White Bandit Mask plan is cancelled with no live receipt. Native cross-profession execution, draft shopping and live purchase confirmation remain pending. See [client evidence](CLIENT_EVIDENCE.md).

21 November 2026. Build 0.2.31-dev adds per-material Shopping actions, one-click Clear, saved Create batches, fast live vendor dispatch and the FluxUI Restock and follow-up actions. The saved Free Action Potion job reproduced a blocked 9-of-10 Blackmouth Oil task despite ten oils physically carried. A desktop replay replaces the remaining work with the ready root craft and preserves the nine confirmed oil crafts. Further fixtures cover a final craft result arriving after the Forever terminal event and corroborating all exact successful casts with carried output. The live 4-of-5 record predates the fix. Native verification of the final result timing and the new owner buttons remains pending.

21 November 2026. Build 0.2.32-dev records the carried-output baseline at the final native crafting intent, after the profession form and queue callbacks have run. Desktop tests cover carried counts changing during preparation and an unavailable final count. A Shopping material search prefers Auctionator when available and forwards the outstanding quantity. Its fallback fills the native search box. The older Forever vendor receipt now counts as native evidence. The revised craft and shopping paths still need live confirmation.

21 November 2026. Build 0.2.33-dev resumes a profession switch when the requested profession becomes ready on a later publication. The player still presses Process to craft. When a selected shopping job's remaining units are purchased, the same row can prepare a quote for another accepted job while the first job's items await mail. New craft and acquisition records retain the issuing addon and client builds across reload. The new paths passed desktop validation. Live confirmation remains pending.

21 November 2026. Build 0.2.34-dev compares auction depths for intermediate and raw materials and accepts exact stack approvals. Shopping shows item icons, coin costs and incoming quantities. The same temporary orders appear in FluxUI Restock. Compatible repeat orders share one active queue row while preserving their reservations and receipts. Completed steps leave the active list, and clearing issued work records its result before canceling the remainder. Forever can settle deterministic crafts from exact successful player casts and the matching carried output when a profession result event fails to arrive. The 23:30 native save confirms earlier vendor and auction purchases through the final five-potion craft. The Green Silk Pack timeout and its updated completion path were reproduced on the desktop. The player confirmed the quantity scan updated the plan in Forever. Buying a quoted mixed-plan stack through the new Restock rows remains to be verified in-game.

21 November 2026. Build 0.2.35-dev makes Create accept the full request before attempting a native batch. The user interface fixture requests five, crafts two using the job's own reserved materials, queues another five with no available stock, and completes the first job's remaining three on Process after the materials arrive. Mixed material tooltips report the savings of the selected make-and-buy route against buying all of the intermediate. Both behaviors have desktop coverage.

22 November 2026. Build 0.2.36-dev keeps an exact per-material search available when no offer fits the accepted budget and quantity. FluxUI resumes a queued quote after a browse interruption on an explicit **Find offer** click, while its native purchase-dialog checks stay in effect. The actual owner fixture exercises both legacy and modern query handoffs. The companion fixture verifies the exact search quantity and that search leaves the accepted limit and purchase count intact. After reloading in Forever, the player clicked **Find offer** and confirmed the row showed **Buy** and a price. No live purchase was requested for this check.

22 November 2026. Build 0.2.37-dev compares the auction cost of the useful shortage against whole vendor packs. The fixture buys two waters at auction for 16 copper, with a vendor pack of five priced at 25 copper. It runs against plans originally sourced from auction or vendor. Both plans retain a single requirement while the items await mail. Another fixture leaves an unmatched requirement for the next qualified merchant visit. The extended owner bridge checks the minimum useful quantity against both auction generations. The live vendor-versus-auction purchase remains unverified.

22 November 2026. Build 0.2.38-dev exposes the exact item IDs used by unfinished craft steps through the existing FluxUI bridge. The queue fixture covers saved jobs, paused work, intermediates, partial completion and clearing an in-flight batch. FluxUI checks the same material set for junk marking, bag display and the final sell or destroy decision. Existing junk preferences persist through the temporary hold. In-game validation is pending.

22 November 2026. Build 0.2.39-dev preserves the selected shopping order across Auctionator searches, waits for active paging and lets the player review a current offer when a cached estimate is too low. The fixture buys one displayed stack at a time and prepares the next stack or material on the same button. The player confirmed the Shopping List docked below the auction tabs and showed Buy and a price in Forever. The new path presents Blizzard's original Create controls and observes the matching player craft for queue reconciliation. The revised purchase and native Create press still need in-game checks.

22 November 2026. Build 0.2.40-dev allows Create All and Queue All to use craftable intermediates from unreserved carried materials. The Red Mageweave Bag fixture queues 25 bolts followed by five bags. Create All prepares the bolt step first and Queue All holds the same work for Process. After Search, Find offer can display a current listing for an ordinary cached-price order in a single lookup. A separate press buys the displayed quantity and the following offer stays read-only until the next press.

22 November 2026. Build 0.2.41-dev offers **Retry** for the saved Forever block reported under 0.2.38-dev. It checks the original actor, recipe, build, carried output and required inputs. The existing task returns to Pending after the explicit retry. The previous evidence and the dependent steps remain in the order. **Process** prepares the next native action. Other uncertain results still use Review.

22 November 2026. Build 0.2.42-dev carries the approved operation count from the accepted queue into Blizzard's Create field. The Restock reminder and flowchart open the same job. The desktop fixture verifies the full 25-bolt and five-bag order through confirmed carried output. The HUD layout tests cover the raised profession layer and return to the usual HUD layer. Native clicks and stacking remain unverified.

22 November 2026. Build 0.2.43-dev prepares a queued recipe on Forever when search or filtering hides its normal recipe row. Both Process and the Restock reminder verify the learned recipe and preserve the current filter. The ready state or blocker appears beside Blizzard's Create and in the docked workbench. The filtered-prerequisite desktop regression and incorrect-recipe guard pass. Native execution still requires confirmation.

22 November 2026. Build 0.2.44-dev keeps a prepared batch armed when the player expands the full native pane. It restores the authorized quantity when Blizzard resets its amount field while the same job and recipe remain armed. The workspace test restores 25 after a native refresh, completes 25 bolts and five bags, then leaves normal native quantities alone. The player reported that Blizzard's Create started a cast. The later native view showed a quantity of one and 125 carried cloth, and the available save still recorded zero queue progress. Full live batch reconciliation remains unverified.

22 November 2026. Build 0.2.45-dev gives Forever a Skillet-style click-driven Process route for eligible ordinary recipes. The Workbench and FluxUI reminder use the same eligible queue step and publish the exact batch. The task is journaled before dispatch. Proven refusal waits for another Process press to open Blizzard's native Create, and ambiguous outcomes use queue review. A replay of the prior stopped bolt order retains 12 confirmed bolts and replans the last 13 bolts and five bags from carried stock. Native direct dispatch acceptance remains pending.

22 November 2026. The player confirmed one Process click started the Bolt of Mageweave cast in Forever and then reported an interruption leaving Check result. Build 0.2.46-dev tracks the player cast GUID and reopens the same task after an identified stop with zero results, idle crafting and unchanged inputs and output. A verified partial result reduces the remaining quantity. Older eligible stopped attempts can use Replan from bags. Desktop regressions pass for exact interruption, partial output, changed stock, a foreign cast GUID and a separate resume click. Native interruption recovery remains unverified.

22 November 2026. Build 0.2.47-dev shows the blocking queue job's recovery action while another recipe is being browsed. A stopped Red Mageweave Bag order previously left Process unusable while Mooncloth was selected because the footer considered only the selected recipe's job. The workspace regression exposes the appropriate recovery for the stopped job and verifies a separate craft click remains required.

22 November 2026. Build 0.2.48-dev prefers ready tasks in the open profession and then considers ready tasks across the other learned professions. The workbench and companion Restock reminder keep the accepted task through a Forever switch. The client adapter uses Forever's acknowledgement for a new skill and the native Recipes tab to reveal an already loaded skill. Eligible interruptions can rebuild remaining work from current bags in the background or on the same Process click that submits the next batch. The rebuilt order preserves its history and begins only on a user action. Desktop cases cover a blocked recipe with a ready alternate profession, delayed readiness, exact queue focus, idle recovery and one-click recovery plus craft. The player confirmed that one click switched to Tailoring and left Process ready in Forever. In-game automatic recovery remains unverified.

22 November 2026. Build 0.2.49-dev increases workbench and flowchart text and shows the current recipe or material on collapsed orders. The workbench and execution fixtures verify that the visible quantity falls from five to four after the first confirmed one-output craft, holds after interruption, and clears after completion. The native visual layout and live event timing still need in-game verification.

22 November 2026. Build 0.2.50-dev uses FluxUI's observed merchant bundle price to filter the Auction House Shopping List and its FluxUI projection. The Forever queue snapshot recorded nine Fine Thread and three Green Dye at 90 copper each from a merchant. The fixture keeps these out of Auction House Shopping at an equal or higher auction cost, even with an unverified inbox. It also verifies that a cheaper full quantity appears, a shallow low-price tier is insufficient, and an explicit live check can find a cheaper offer for a merchant material. Native verification remains pending.

22 November 2026. Build 0.2.51-dev batches compatible crafting chains when their materials are carried and their receipts are settled. A read-only replay of the saved Forever queue used the original three one-bag orders and prepared all 15 Bolt of Silk Cloth crafts before Green Silk Pack. Desktop fixtures verify that three bags wait for the bolt batch, five already made bolts leave ten to craft, and missing cloth leaves the original orders available. In-game dispatch still needs verification.

22 November 2026. A Forever Green Silk Pack batch timed out with no matched spellcast or profession result. Build 0.2.52-dev verifies a deterministic dispatch through matching carried output and exact reagent consumption. A local final craft can also settle from matching self-creation notices and confirmed reagent consumption when the net bag gain is lower. Desktop regressions cover full and partial results, duplicate notices and inconsistent reagent counts. The live event sequence still needs verification.

22 November 2026. Build 0.2.53-dev fits the native backdrop to the resized Forever crafting page and covers the native form and Create controls while the workbench is embedded. Compact queue rows give progress its own line. Auction controls wrap below the toolbar when needed. Resize fixtures verify 640 × 462, normal-size return, and restoration for native mode, the profession book, and gamepad mode. Live appearance remains unverified. [Forever Camelot crafting page](https://github.com/Gethe/wow-ui-source/blob/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_Professions/Camelot/Blizzard_ProfessionsFrame.xml#L65-L75).

22 November 2026. Build 0.2.54-dev fixes an opening-time error when Blizzard's backdrop size query fires a nested size-change event. The resize fixture simulates that event and an unavailable initial size, then checks that the workbench opens and the compact backdrop still fits after layout completes.

22 November 2026. Build 0.2.55-dev leaves clipping with Blizzard's recipe scroll list and remeasures visible recipe names after the list resizes. The desktop fixture restores zero-width names while inventory is settling, gives names priority in narrower rows, and restores cached profit as room becomes available. Native verification of the reported Alchemy view remains pending. [Forever recipe row initializer](https://github.com/Gethe/wow-ui-source/blob/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_ProfessionsTemplates/Blizzard_ProfessionsRecipeList.lua#L309-L327).

22 November 2026. Build 0.2.58-dev implements REQ-31 for MoP Classic, Anniversary and Era. Full-TOC fixtures open the legacy host before recipes are ready, populate the Flowcraft list after a native update, switch professions and restore the native panel's alpha when closing or entering Native UI. Legacy execution fixtures verify the unique live selection, reject ambiguous rows, expand collapsed headers from a player action and recover a partially completed batch without a linked recipe spell. Native layout, controller reachability and cast delivery remain pending.

22 November 2026. Build 0.2.59-dev implements REQ-32. Classic fixtures identify learned crafting-window openers before their recipe catalog is read, update the rail when skills change, verify each tab's spell binding and retain a visible Overview and selected-state indicator during resizing. Era and Anniversary fixtures cover the Enchanting tab's handoff to the native Craft window. Live appearance and native clicks remain pending.

22 November 2026. Build 0.2.60-dev implements REQ-33. The planner uses item-scoped readings from native commodity searches and the FluxUI Check prices scan. The desktop regression verifies two units at 4s 56c and subsequent tiers, changes between 25 and 500 units, weighted unit prices, after-fee profit, Shopping List totals, purchase invalidation and fixed accepted limits. Live Auctionator and Auction House event delivery remain pending. [Forever auction result schema](https://raw.githubusercontent.com/Gethe/wow-ui-source/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_APIDocumentationGenerated/AuctionHouseDocumentation.lua).

22 November 2026. Build 0.2.61-dev implements REQ-34. Skillet's local `UI/MerchantWindow.lua` submits unlimited reagents back to back and splits orders at the merchant stack limit. FluxLogistics now gives different materials independent receipts and sends unlimited stock in native chunks through the FluxUI owner. The fixture sends 20 and 10 Fine Thread, then 10 Green Dye, before any bag update. It also covers declined or uncertain chunks, out-of-order deliveries and merchant closure. Native purchase timing remains pending. [Forever merchant stack controls](https://raw.githubusercontent.com/Gethe/wow-ui-source/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_UIPanels_Game/Vanilla/MerchantFrame.lua#L490-L573).

22 November 2026. Build 0.2.62-dev lets a manual Process click use the available batch for the final craft once the prerequisite tasks are complete. The saved Green Silk Pack order had six packs remaining after its bolt step completed. Replaying with the screenshot's carried quantities limits the final step to five. The new execution fixture submits five in one click, preserves the sixth on the same order and protects another order's reservations. It covers partial acquisition and a later refill. In-game dispatch remains pending.

22 November 2026. Build 0.2.63-dev applies the same final-step rule to FluxUI Restock's Open profession and Craft actions. The HUD offers five crafts when the six remaining Green Silk Packs have materials for five and the bolt step is complete. An in-flight acquisition still blocks the craft, and an unfinished chain still requires the full order's carried inputs. FluxUI keeps unavailable vendor and mailbox reminders as fallbacks for ready crafts and profession actions. In-game verification remains pending.

23 November 2026. Build 0.2.64-dev lets a manually selected recipe enter the queue with a missing named tool or station. A two-glove Dreamweave order retains its prerequisite crafts and shopping requirements while away from the Spinning Wheel. The queued craft still checks the live requirement before starting and can resume as soon as the client reports the wheel nearby. Native verification remains pending. [Forever recipe validation](https://raw.githubusercontent.com/Gethe/wow-ui-source/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_Professions/Blizzard_ProfessionsCrafting.lua#L595-L609).

23 November 2026. Build 0.2.65-dev marks unmet named requirements red in Flowcraft and follows the live station result for the draft or the current queued step while the workbench is visible. The FluxUI Restock **Craft Missing** action can accept the item and its shopping requirements before the station is reached. Passive Restock continues to use currently available recipes. The desktop fixtures cover moving into and out of range, exact Auction House scan coverage and the live execution gate. Native verification remains pending. [Forever requirement display](https://raw.githubusercontent.com/Gethe/wow-ui-source/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_ProfessionsTemplates/Blizzard_ProfessionsRecipeSchematicForm.lua#L681-L699).

23 November 2026. Build 0.2.66-dev adds a rank bar for recipes with skill-ups available on an uncapped profession. Its orange, yellow and green fill follows the observed recipe difficulty on a gray track. It shows the current rank and the client's reported gain when available. It updates on skill changes without a new timer. The scale fixture measures 24 to 12 graph paints for 12 settled recipe switches, two to one paints for a nine-selection burst, and 12 to zero draft rebuilds for unchanged profession and mail notifications. A real carried-material or catalog change still refreshes the draft. Native frame-time and visual verification remain pending. [Forever skill and recipe fields](https://raw.githubusercontent.com/Gethe/wow-ui-source/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_APIDocumentationGenerated/TradeSkillUITypesDocumentation.lua#L360-L398).

23 November 2026. Build 0.2.67-dev draws Skillet-style orange, yellow, green and gray bands behind current skill. It shows the transition ranks below the bar. The source uses the exact supported builds' SkillLineAbility records and Skillet's midpoint for the green band. The workbench uses the current difficulty color when the exact spell is unavailable or the range disagrees with native recipe data. The client adapter also resolves rank and cap from the matching open profession when the per-recipe result has no rank. Desktop fixtures cover boundaries, cap clipping and rank-only updates. Forever 71037 rendered Limited Invulnerability Potion at 261/300 with thresholds 275, 295 and 315. Switching to Fire Oil hid the bar and returning restored it. [Build-specific threshold data](https://wago.tools/db2/SkillLineAbility?build=1.60.1.71037).

The 30-minute modeled idle run replayed 360 unchanged profession and mail updates. The candidate did no draft rebuilds or graph paints, compared with 360 of each on the baseline. A 121-item snapshot used two reliability reads instead of 122 and rejected a generation change during capture.

The live Forever test reloaded 0.2.67-dev, opened Alchemy and switched between Fire Oil and Limited Invulnerability Potion. Blizzard's enabled addon profiler reported no FluxLogistics ticks above 1 ms during a 30-second idle sample. Two separate 12-switch replays observed nine ticks above 1 ms and zero above 5 ms, respectively. The final selection returned to Limited Invulnerability Potion. Native input was sent to the verified idle game window with foreground focus and profiler settings unchanged. Live validation was limited to Forever.

23 November 2026. Build 0.2.68-dev moves the selected recipe's difficulty bands to a thin line beneath the profession rank bar. The line shares the visible skill scale and marks the player's current rank. Hovering shows the transition ranks and any reported skill gain. Red marks ranks below a verified recipe starting rank. The Forever and Classic fixtures cover alignment, resize, recipe changes, capped skill, Native UI, the Profession Book and docked crafting. The four client packages pass manifest load checks. No WoW client was running for a live visual check. [Rank-bar frame](https://github.com/Gethe/wow-ui-source/blob/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_ProfessionsTemplates/Blizzard_ProfessionsRankBar.xml#L38) [Skill rank fields](https://github.com/wowdev/WoWDBDefs/blob/master/definitions/SkillLineAbility.dbd#L603-L616).

Build 0.2.69-dev anchors the 5-pixel Forever strip to the visible native fill and uses the same profession rank source as the header. For recipes with unverified thresholds, the active difficulty colors the progress up to the current rank. Desktop tests cover Runecloth Bag at Tailoring 237/300, including the 230, 245 and 260 thresholds and an inconsistent recipe rank of 300/300. All four package loads pass. Live rendering remains unverified with WoW closed. [Native rank update](https://github.com/Gethe/wow-ui-source/blob/734f065329cff4992835b01a84f210a297db91b6/Interface/AddOns/Blizzard_ProfessionsTemplates/Blizzard_ProfessionsRankBar.lua#L120-L160).

24 November 2026. Build 0.2.70-dev spreads deferred workbench searches across frames and discards unfinished searches on a new selection. A bounded cache reuses the route only after stock, prices and other planner inputs are read again. Queue acceptance still revalidates the plan. Recipe switches avoid a redundant queue repaint, profit refreshes update the affected visible rows, and the graph avoids redundant widget writes. Compared with a frozen 0.2.69-dev desktop fixture, the eight-switch 50-item scenario reduced aggregate workbench CPU from 570 ms to 170 ms and the heaviest callback from 78 ms to 6 ms. Its distinct route searches fell from eight to two. The 1,636-recipe viewport fixture fell from 4,708 to 330 row visits with 209 quotes in both versions. The 30-minute modeled idle run performed zero plan searches and graph paints. The scope of these measurements is the desktop fixture. Live frame timing remains unverified with WoW closed.

Build 0.2.71-dev lets the selected recipe finish under repeated inventory and item-data notifications. It then rechecks the observations while keeping the first result visible. Switching recipes still cancels obsolete work. A failed deferred search receives one synchronous retry and allows another click on the same recipe if both attempts fail. The regression tests cover notification bursts, updated stock, and retries. A Lua 5.1 replay of five White Bandit Masks used the saved Forever recipe with both commodity and classic auction stack fixtures. Both searches displayed the graph. Live verification remains pending.
