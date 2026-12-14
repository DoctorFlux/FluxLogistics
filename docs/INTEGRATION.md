# FluxUI integration and rollback

## 12 December 2026 Stockpile side window and quote review

The Auction House launcher calls `Flux.AccountInventory.OpenStockpile(nil, auction)` to place the editor beside the Auction House. FluxUI owns the resulting window. The companion retains its standalone Stockpile editor fallback and native scoped shopping pane.

The queue and native auction owner exchange the Stockpile policy key, job ID and plan revision. A capped exact scan may release that matching prepared quote. Native purchase ownership prevents releasing a submitted or confirming operation. A fresh offer supersedes only an untouched queue plan and preserves its stockpile destination. The current cap and fresh reviewed quote are verified at native checkout. Accepted crafting ingredients stay bounded by their approved spend as well as a shared order-level limit, which includes recorded issued and settled purchases.

## 12 December 2026 Logistics actions in the expanded mailbox

`Flux.AccountInventory.actions.ListMailboxLogisticsActions()` supplies up to eight current-character actions while the native mailbox is available. Each row includes the order and item IDs, quantity, phase, exact requested identity when known, parcel reference when present, and verified peer or outbound recipient when available. The row also carries the order revision and selected stack identity. The optional action list persists after Pending reminder expiry.

The host passes the full row to `ProcessMailboxLogisticsAction(row)` and receives success, localized feedback and the reason code. Preparation opens Send Mail through the existing order flow. Sending uses the tracked draft or prompts for native Send. Collection and inspection follow the shared receipt and recovery paths. The current character, revision, phase, quantity, selected stack and parcel reference are validated again. An owned staged draft has priority, and storage and native draft ownership checks remain in the dispatch path.

The companion calls the optional `Flux.Mail.NotifyLogisticsOrdersChanged()` when orders change so the owner can coalesce a visible refresh. FluxUI owns mailbox presentation and native mailbox lifecycle.

## 12 December 2026 Tracked supply costs and Flowcraft settlement

Tracked ordinary material orders resolve the sender and recipient to verified account cost owners. `NetworkOrders` captures a lot proof before submission. A confirmed send moves the exact variant lots to the FluxUI acquisition ledger's `FL-NET` reference. If the acknowledgment is lost, the exact recipient envelope and the saved unchanged lot proof can establish transit on inspection. Confirmed collection transfers the matching lots to the recipient. Confirmed return restores the sender's lots. The Mail Storage transport uses its existing cost service.

`Planner` retains the reagent item link on graph nodes so Flowcraft can qualify the transferred variant's historical cost. The display recalculates from observed lots while the accepted procurement values stay fixed. Queue approval reserves quantities. The craft settles the corresponding FIFO lots after the native completion and matching carried changes are verified.

## 12 December 2026 Stockpile auction purchase and banker receipt

FluxLogistics passes the approved Stockpile policy and exact listing to FluxUI at checkout. The auction owner records the confirmed copper against that variant. The purchase order credits a verified carried gain after the auction mail arrives. Account Inventory then routes the same carried variant to the assigned banker and sends it under a `Flux Transfer` reference. FluxUI holds the attributed lots during transit and moves the proportional cost after each matched attachment and carried gain. The Stockpile history associates the purchase and the confirmed account transfers with the same item identity.

## 12 December 2026 Exact Account Inventory stock requests

Account Inventory passes its normalized `row.identity` to FluxLogistics for clicks and the item quantity picker. `Orders.StockRequestKey(itemID, identity)` returns a verified variant key, or the numeric item ID for a legacy request. Stock request limits, edits and decrements accept an optional final identity. `Orders.Create` accepts `requestedIdentity` for an item order. The selected character, location and signed click delta keep their existing meaning.

The Account Inventory bridge reads the identity-keyed projections by passing `true` as the final argument to `GetRequestedAccountStock`, `GetRequestedStock` and `GetVisibleCharacterStock`. Calls that omit this setting continue to receive item-ID totals. Exact orders require matching supply evidence, live stack authorization and matching receipt observations. Observations missing variant evidence stay eligible for the existing item-ID workflow.

## 12 December 2026 Stockpile assigned destination

Stockpile reads `Flux.AccountInventory.GetAssignedStorageDestination(item, policy)`. The item supplies its numeric ID, exact identity and optional link. FluxUI applies its shared routing precedence and resolves the item category. The optional policy supplies the editor's destination and overflow assignments. Stockpile uses the returned owner ID to count matching held stock. When the companion runs with an older FluxUI that lacks this method, it uses the previous destination lookup.

## 12 December 2026 Stockpile market reference and current offers

For a below-market Stockpile policy, Policy options includes the market reference source. Flowcraft settings retains the shared provider and fallback behavior. Choosing Auctionator or TradeSkillMaster requires a qualified quote from that provider. Live auction can be the reference with no discount. A positive discount needs an independent quote of known age. TradeSkillMaster DBMarket currently reports unknown age through the existing adapter and cannot establish the discount. Purchases continue through the existing Shopping List and use current auction observations.

## 12 December 2026 Legacy Mail Storage saved roots

The migration bridge uses FluxCraftDB when FluxLogisticsDB contains no Mail Storage journal. If FluxLogisticsDB contains a journal, it remains authoritative. Its saved layout takes precedence when present. FluxUI validates the copied mailbox records before marking the import.


## 12 December 2026 Exact Stockpile transfer reserves

Account transfer previews and staging use the carried count for the protected variant. Matching stacks share the reserve allowance. Other known variants do not consume it, and ambiguous links require exact evidence. Older planner integrations and base-item policies use the existing item-ID reserve checks.

## 12 December 2026 Stockpile routing identity

Account Inventory and mailbox routing ask Stockpile to match the row's identity against the policy. They use the same normalized link selected by the purchase and stock-counting paths. The numeric routing fallback supports base identities; resolved variant policies require an exact inventory row.

## 12 December 2026 Exact pickup receipt

The optional exact pickup verifier captures a carried variant baseline before the take. FluxUI requires native inbox progress and a matching carried gain before completing the take. A timed-out exact pickup leaves the receipt for reconciliation.

## 12 December 2026 Exact auction mail pickup

The shared mail planner selects paid Stockpile stacks by normalized variant and checks the live attachment link again before taking an item. Exact claims are separate from ordinary item-ID demand. Eligible partial stacks can fill the claim within the existing bag capacity and mail pacing.

## 12 December 2026 Exact listing inbox status

Exact listing requests ignore the shared item-ID mail pool. An acknowledged purchase remains pending until verified collection. Its arrived quantity is bounded by the current provider's observed variant links and by the inbox baseline established at checkout.

## 12 December 2026 Exact listing collection

Stockpile captures a verified carried variant count before submitting an exact auction listing purchase. Bag observations settle only gains of that variant. Existing open and released receipts created before the variant baseline was introduced establish a baseline on their first reliable observation.

## 12 December 2026 Stockpile variant evidence

The Stockpile panel reports physical, stored and incoming quantities against the same normalized item identity used for listing eligibility. ID-only observations remain uncertain for detailed policies, including when a mail provider has a count but no hyperlink. When an ID-only policy's item link is cached, Stockpile uses that resolved identity for stock counts and listing selection. Checkout checks the saved listing's variant again before purchasing.

## 12 December 2026 Stockpile and crafting holds

Stockpile uses FluxUI's owner- and location-qualified reservation reader for physical items. Confirmed holds reduce target coverage when a policy excludes reserved stock. Possible holds reduce reported availability without triggering replacement purchases for ambiguous variants. Mail Storage and incoming quantities keep their existing coverage rules. Older FluxUI installations retain the carried-order fallback.

## 11 December 2026 Stockpile coverage from Mail Storage

Stockpile uses the matched Mail Storage records from the shared Account Inventory snapshot. These parcels count toward the target separately from bags and bank or pending deliveries. The Stockpile panel shows those counts and revalidates the target before an accepted purchase.

## 11 December 2026 Stock request click limit

The Account Inventory bridge passes signed increments to the order service. The positive bulk shortcut adds up to ten available units, so a request for five out of ten reaches ten. The same transaction checks reservations for pooled and single-character requests. Explicit quantity entry keeps its existing validation.

## 11 December 2026 Large mailbox stock requests

Direct requests sourced from mail can prepare a native envelope as soon as the carried stacks fill it, or use a shorter envelope when the bags have no generic free slots. The remaining request and pooled reservation stay open while each confirmed parcel is collected by its recipient. The existing per-client attachment limit, configured pickup cadence, eligible recipients and send confirmation still apply.

## 11 December 2026 Account Inventory cooldowns and Mail Storage requests

The shared inventory bridge receives the craft record directly for each pooled tile. It clears the cooldown when a tile switches to stock or is hidden. Mail Storage clicks use the existing mail request locations and reservation counts. The storage owner directory can resolve a known mailbox when the bag provider has no character record. The mailbox and standalone view both send signed increments and refresh their badges. Native verification is pending.

## 11 December 2026 shared mail pickup cadence

Automatic source pickups and tracked deliveries use FluxUI's Opening Speed and retain their existing receipt and native-command gates. A verified storage pickup wakes the existing storage owner. The storage and tracked-mail timing fixtures, all 96 desktop suites, and five simulated client packages passed. Native throughput checking remains pending.

## 11 December 2026 Account Inventory request increments

The Account Inventory bridge passes signed stock request increments of one or ten. Reductions release editable reservations within the selected scope and preserve issued deliveries. A pooled reduction affects only the account portion of a shared request. All 96 desktop suites passed on Lua 5.1. Live click verification is pending.

## 11 December 2026 manual stock movement and mailbox receipts

The companion stock adapter watches the shared FluxUI bags, personal bank, Warband bank and inbox observations. Bank and Warband changes use the existing coalesced stock refresh. Manual mail pickup reaches the same carried-stock checks as an addon-triggered pickup. FluxUI owns the physical mail and wallet reconciliation for both inventory providers.

The maintained desktop run passed 96 suites and the five simulated client package loads. Live timing and native mailbox and crafting verification are pending.

## 11 December 2026 Account Stock entry to FluxUI

The Account Stock screens show a Flux Account Inventory button when the owner's Open action is available. The launcher passes the current item search to FluxUI. The source window closes after a successful open. An unavailable or temporarily refused owner leaves the existing Account Stock view available.

## 11 December 2026 multi-stack requests from Mail Storage

Remote orders whose source is mail use the existing exact-stack batching flow after the sender has qualified carried stock. A partial shipment made by an older version retains its original tracked envelope. Reconciliation on the sender opens the unsent units as a separate pending parcel once. Native recipient, reservation, attachment and acknowledgement checks still govern each send and pickup.

## 11 December 2026 Account Inventory stock details

The optional version 1 action `GetStockHolds()` returns a reader for one current-world snapshot of accepted orders and carried queue commitments. Read by provider character key, location, and item ID. The result gives the holding quantity for that location and, for bags or bank, the holding quantity shared across both. Warband reads use a shared location with no character key. A missing result means the corresponding order scope is unqualified. A qualified scope with no active hold returns zero. FluxUI uses its own inventory observations to attribute these quantities and the companion refreshes open stock status searches when queue, order or Stockpile state changes.

## 11 December 2026 stale character removal

The optional HasCharacterDependencies action checks Stockpile destinations and pending Logistics order participants before FluxUI removes a cached inventory character. It reads the target actor's own world partition. FluxUI owns the confirmation and provider deletion.

## 11 December 2026 Account Inventory character details

The optional GetCharacterProfessions action supplies observed profession names and known rank ranges to FluxUI's selected character details. It reads a qualified character's saved same-interface profession summary. FluxUI merges it with names from the linked native cache.

## 11 December 2026 legacy auction sale cost review

The optional Account Inventory action reads the open final seller invoice through AuctionSales and repeats the native selection and invoice checks at confirmation. FluxUI owns the explicit identity choice, FIFO debit, and receipt history.

## 11 December 2026 profession and reagent storage rules

Account Inventory's optional GetStorageProfessionIndex action returns observed profession IDs and display names keyed by item ID. The companion builds it once per current catalog snapshot using complete learned recipes observed on the account's characters for the same client interface. Other characters contribute only item classification and their saved snapshots stay read-only. Qualified outputs and alternate reagent inputs contribute to the index. Catalog changes schedule the owner's existing inventory refresh.


## 11 December 2026 accepted bank offer protection

The exact Logistics bank offer now uses the eligible personal-bank count. The companion qualifies each row by ordinary restock or craft permission and shares the available stock across grouped orders. FluxUI rechecks the bank before each protected move. The optional refusal callback releases a pending journal only if the owner attempted no command.


## 11 December 2026 Stockpile bank restock limits

The existing Stockpile restock option publishes its permission and minimum reserve through FluxUI's planner bridge. The ordinary bank restock owner applies the limit to accessible physical stock. Exact queued Logistics offer execution remains on its existing approval path.


## 11 December 2026 Stockpile disenchant protection

The existing Stockpile Policy options menu exposes Allow disenchanting. By default an enabled policy prevents addon-assisted disenchanting. An exception above the minimum reserve changes only the disenchant decision. The Junk list and merchant continue to use existing protection and saved rules. A positive reserve keeps the item outside the item-wide automatic junk worklist.


## 11 December 2026 personal salvage cost debits

The existing personal CraftSalvage receipt also submits a disposition for the selected carried target when one native cast consumes the per-cast input amount. It uses the owner's cast GUID and a fresh snapshot from the original inventory source. The observed outputs keep their existing catalog behavior.


## Craft and sale receipts for the cost ledger

FluxLogistics supplies confirmed native output and carried material evidence to FluxUI. The paired before and after counts use the same inventory source generation. Structured reagent returns reduce the expected debit and are checked against the observed change. Exact output with unresolved or partly unpriced materials retains unknown cost. The existing owned-auction observer can debit a sold lot when its matching sale notification, quantity and exact item link are available.

## Manual acquisition costs

Enter manual acquisition cost and correct recorded cost from the Account Inventory item menu. FluxUI checks carried quantities, validates the selected variant, and records the assignment or correction. Stockpile displays historical coverage, spent copper, the latest recorded unit price, and available replacement estimates. Historical Flowcraft consumes one display allowance across verified aliases without writing the queue.

## Cost custody for Account Inventory mail

The FluxUI owner holds original lots in transit after a referenced Account Inventory parcel is sent. Historical Flowcraft reads the receiving character's attributed lots after the verified pickup. Splitting one historical allocation between graph nodes preserves the rounded total. An ordinary message with lost or changed reference remains unqualified for automatic attribution. Accepted purchase limits stay in the queue.

## Account inventory and stockpile upgrade

The Mail Storage owner can accept a verified attachment selection from the companion's stock and crafting pickup flow. A managed candidate is rechecked in FluxUI before the native action. The companion continues to handle compatibility with older owners and ordinary inbox pickup.

Adding to a stock request restarts the 30-second Pending reminder for all ordinary stock requests from that character. Count badges read the open order quantities independently of the reminder.

FluxUI supplies `Flux.AccountInventory`, `Flux.AcquisitionCosts` and `Flux.MailStorage` version 1. FluxLogistics owns Stockpile policies and purchase limits, recipe and order browsing, reservations, and the procurement and crafting queues. Account Inventory entry points hand physical browsing to FluxUI. The account stock request, recipe and job controls continue to run through FluxLogistics.

Open **Stockpile** from Flux Account Inventory, or use `/fluxstockpile`. Drop a bag item on **Drop item**, the item field or the **+** cell. You can also enter its ID or link. Set a target and maximum price per item in copper, then save. Policy options include quantity bounds, budgets, minimum reserves, price references, purchasing character and storage destinations. The panel shows physical stock, incoming stock, reservations, historical value and eligible offers.

Stockpile calls the optional `Flux.AccountInventory.RegisterStockpileEditor(open, receiveItem, minimumSize)` at `READY`. FluxUI owns the embedded host and uses the supplied 600×370 minimum for the editor. Older FluxUI builds accept the same callbacks without the size. The drop callback validates the exact item, opens its account target prompt and clears the cursor. When the cursor tuple omits the link, the callback reads it from the native cursor item location when available. An unavailable link or variant conflict leaves the cursor item and the current target intact.

A card converts the three coin fields to one optional copper cap using the existing policy validator. Blank or zero clears the cap. A pending Stockpile purchase protects that policy from editing. The standalone view’s Back button opens Flux Account Inventory through its normal entry point. The embedded host owns its own Back action and restores the previous size and filters.

A Stockpile item card can prepare a purchase through `Logistics.SelectStockpileCheckout(job)`. The card calls `Logistics.BuyStockpileCheckout(policyKey, shownQuote)` on the player's Buy action. The service verifies the current quantity, total copper, job ID, requirement ID and plan revision before invoking the existing native owner. Preparing the quote and refreshing the card only update observations.

Crafting uses the eligible configured storage owner returned by FluxUI. The planner stores exact requested identities with material dependencies and preserves item-wide and variant reservations. The craft preparation owner uses only verified carried receipts from completed direct dependencies attached to that craft. A receipt can satisfy the accepted craft without a second deduction for the remote reserve when the inventory adapter verifies no protected copies can be selected.

At the Auction House, use **Find live offer** and **Queue shown purchase** for one item, or **Fill all items** to check eligible shortages across categories. These actions prepare purchases in the **Stockpile Shopping List**. The **Crafting Shopping List** contains the crafting queue's auction materials. Choose an item in either list or use **Review all** to review that list in order. Each purchase needs a separate confirmation, which rechecks the exact offer, policy cap, budget, funds and bag capacity. A positive below-market discount requires a separate qualified price reference with known age.

A Stockpile session limit counts actual purchase receipts and outstanding queue commitments. The total budget counts the value of remaining attributed lots and the unspent commitments. Cancelling releases unsubmitted work and keeps any submitted purchase reserved until it resolves. Consuming stock frees the attributed total budget while the purchase remains part of session spending.

Click the Flowcraft cost area to select **Auction House**, **Stockpile cost**, **Mixed** or **Additional gold required**. **Estimate at stockpile cap** uses the configured cap for eligible owned materials with no paid-cost record. Recorded purchase costs take precedence. This setting changes the displayed crafting cost and estimated profit. Craft planning can use verified Stockpile materials that allow crafting, subject to the minimum reserve and existing order commitments.

The Mail Storage bridge runs after the companion's SavedVariables load. It imports the legacy parcels, IDs, transfers, relay state, expiry data and window dimensions into FluxUI, retaining the original legacy records. Companion shipment intents and native receipt ownership continue through the existing tracked-mail contract. The companion package contains only the bridge for physical Mail Storage. Review the migration status before uninstalling the companion for a standalone start. Rollback requires the matching precutover addon sources and copies of both SavedVariables roots with the client closed. Preserve the upgraded roots while reviewing mail actions carried out since upgrade.

The legacy `MailStorageBrowse` inventory surface has been retired. The account inventory and mail windows serve distinct workflows. The migrated storage fixture now reads the FluxUI owner directly. See the [owner implementation and rollback notes](../../_FluxUI/docs/ACCOUNT_STORAGE.md).


## Ownership

FluxLogistics observes bags, bank and mail via `Flux.Inventory`. FluxUI uses its built-in backend until a compatible loaded Syndicator becomes ready, then publishes through the same facade. Readiness and reliability are required before a count is accepted. The Catalog uses FluxUI profession observations, with live recipe/session qualification in the client adapter. Market adapters use Auctionator's public API or the selected TSM expression. A known output variant requires a matching market record before displaying an estimated sale result. Cached price age and provenance remain estimates.

The planner's revision identifies the recipe/catalog snapshot, observed inventory, selected quotes, qualified offers, quantity and policy. A preview carries the goal, graph, ordered tasks, allocations, acquisition requirements and cost summary. Queue acceptance validates its revision and exact planned action data before saving. Estimates travel with the accepted plan. An explicit edit creates a replacement for remaining work and preserves the previous job's action history.

Local stock targets use unallocated guaranteed output from accepted, pending crafts. The covered chart shows the requested target, its carried units and its commitments. Future output contributes to planning coverage while carried receipts continue to come from the inventory provider.

## Version 1 owner bridge

`Flux.RestockPolicy` belongs to FluxUI. FluxUI supplies effective targets, tiers, scope, activity modes, membership, thresholds, flags and count units. `GetDemands({manual = true})` returns the effective rows for manual inspection. Passive orders require the owner's mode and managed setting. Disabled presets retain their state. Ready stock derives from the destination observations. Accepted coverage appears separately.

- `RegisterPlanner` takes `Request(demand, action, context)`, `GetCoverage(demand, ownerQuantity, observedItemID)`, `GetRequirements()`, `GetPlanStatus(demand)`, `IsWorkflowBusy()` and optionally `GetShoppingRequirements()` and `OpenAuctionShopping(parent, entry)`. The optional `observedItemID` identifies the listing item represented in the owner's pending count, including when the preferred item for a tier changes. The shopping projection supplies live amounts for the Auction House submenu. `GetRequirements()` retains the accepted requirements used for reservations. A coverage entry has a stable job identity and outstanding quantity. A confirmed bag receipt reduces the prospective quantity as the owner's physical observation increases.
- The optional `GetCraftMaterialIDs()` returns a read-only set keyed by the numeric item IDs of materials needed by accepted, unfinished craft steps. FluxUI uses it for junk classification, manual junk marking and sell checks. The hold applies to every copy of the item because the junk list is keyed by item ID. It leaves the user's saved junk preferences intact.
- `GetAcquisitionRequirements("bank" or "vendor")` projects temporary materials onto the existing Restock buttons. `AcquireRequirement(surface, selection)` validates the specific job, plan revision, item and current quantity. The bank may use eligible character-bank stock of the same material while respecting other jobs' reservations and any paid auction receipt. Pending actions remain visible until bag confirmation. Manual bag gains also reduce idle shortages. The rows do not become saved presets.
- `GetAcquisitions(itemID, actorKey)` exposes qualified live carried-to-bags vendor and bank routes with location, unit, bundle, price and inventory evidence. The planner subtracts already accepted offers from remaining availability.
- `GetVendorPriceEstimate(itemID)` exposes a typed gold bundle price from current-character observations or the owner catalog. An automatic purchase needs a matching live offer, the accepted quantity and price limits, current funds and an opted-in queued job. A nonexecutable estimate can match a different live pack within its original limits. A live accepted quote retains its exact vendor terms. The merchant Shift bypass defers automatic purchasing. Distinct materials from one craft order are sent in the same merchant pass. Unlimited stock can be split into bounded native-size purchases against one receipt. Pending quantities clear after carried confirmation.
- `ExecuteAcquisition(offer, quantity, validate)` is the owner action path. The accepted offer and remaining job are checked against live terms and native context. Vendor acquisitions distinguish allocated materials still needed from the physical whole-bundle quantity authorized and charged. A newly selected provider can resume an unissued vendor purchase after a reliable carried count. An issued purchase interrupted by a provider switch requires review.
- A lower-priced live merchant offer may fulfill a queued auction requirement through manual Restock or enabled automatic purchase once inbox coverage is verified and the job has no paid incoming units for that requirement. The exact quantity and both accepted spending limits apply across merchant and auction spending. Explicit Buy choices in new plans lock the auction route. An older plan without an approved price needs a refreshed plan before it can buy.
- `GetShoppingRequirements("auction")` projects accepted queue needs, including materials for tasks waiting on a prerequisite craft. The **Shopping List** opens from the crafting queue and appears beside the Auction House for outstanding auction materials. FluxUI's Auction House **Restock** tab projects the same requirements into its temporary rows. The list groups identical materials and applies pending deliveries to its quantity column. **Shop this craft** opens the current draft and its row buttons can accept it and prepare a quote. The list's **Auctionator** button searches all outstanding purchase quantities, including vendor-listed reagents, for price comparison. The profession header's **Auctionator** searches the output and all reachable ingredients. The selected craft route carries its actual quantities, and alternative ingredients are searched for price only. A deliberate **Find offer** click can prepare a quote while FluxUI Restock is active. The row and Restock buttons both validate that quote against the same job, quantity and price limits. One press submits one authorized order or legacy listing.
- An explicit live review can quote an ordinary cached-price requirement against current listings. The temporary quote leaves the plan revision, original estimate and explicit vendor or restock limits intact. A buy click carries the shown quantity and total. The owner and companion reject a later increase or a changed quantity before dispatch. Confirmed spending remains attached to the original requirement and prepares the next quote through the same controls.
- FluxUI's existing restock follow-up button can process a queued recipe after an auction purchase when its carried materials and reservations allow the next craft. It rechecks the displayed job and batch on each press. Opening another profession can require a separate press before native submission. Merchant auto-buy runs on the first safe frame after FluxUI's live inventory index becomes ready.
- FluxUI's optional `ScanLogisticsBooks` callback supplies bounded current auction observations for the recipe's reachable inputs. A larger recipe scan requests consecutive batches of up to 24 items. Each book identifies commodity tiers or indivisible listings and records whether the scan completed. The planner shares those observed quantities across its candidate route. It separates the total budget from the highest approved price and keeps exact listing sizes and limits for stacked offers. A confirmed purchase reduces the queue shortage and invalidates the earlier price observation for that item. A restock request from the Auction House checks current depth and revalidates the stock target before accepting work.
- Direct replenishment for a FluxUI stock target checks the owner's latest destination stock and coverage before a bank move or purchase. The queue assigns remaining room in job order. The same job uses its accepted bank and vendor routes ahead of the Auction House, within the approved quantities and bundle terms. Pending and paid receipts retain their coverage. One-time supply orders retain their accepted quantities.
- Auction purchases check the accepted unit cap, whole quantity limit, remaining budget, current offer, money and context before submission. Auctionator estimates can contain fractional copper. Plan estimates retain that precision, while purchase authorization rounds the unit and total limits down to whole copper. A craft plan can authorize a single auction purchase whose total beats buying a whole vendor bundle. Ordinary Restock applies its own vendor unit-price comparison. With reliable carried counts and a readable FluxUI pending-purchase ledger, a manual Buy can use known incoming coverage before the mailbox is opened. Only observed physical mail counts as collectable. Older providers without the observed-count interface still require a verified inbox. Confirmed purchases continue to count as incoming after their job is cancelled and can supply other jobs. Carried observations determine when a craft can use those materials.

Normal offers manual planning. Open world inherits common targets. Raid/dungeon inherits both. The owner checks eligible passive rules in batches of up to 12, so an unsupported rule cannot continuously block later ones. For each activity, it resolves tier overlap and stable coverage IDs before calculating the uncovered quantity. A bags-plus-bank rule already includes eligible bank stock. A bags-target rule credits a bank withdrawal once it is allocated, then shifts that quantity into ready stock when bags confirm it.

Crafting stays scoped to the current character and client build. Account requests track mail and delivery separately.

## Account requests and mail

The Account views read FluxUI's selected provider and the addon records eligible recipes, orders, reservations and delivery references by character and world. Optional Baganator entry points open the same views. The Account Restock view reads FluxUI character profiles and stages supported edits for the owning character.

FluxUI owns native mail staging, sending and collection. FluxLogistics authorizes the order's sender, recipient and attachments, then tracks draft, send, inbox and carried receipt evidence. Compatible material orders can share a verified draft when the owner supports batching. Purchases for assigned craft work retain their receipt and delivery requirements. [Account milestone status](BACKLOG.md)

## Migration and rollback

On a supported client, first load copies the existing `FluxCraftDB` and `FluxCraftCharDB` into `FluxLogisticsDB` and `FluxLogisticsCharDB` if the new roots are absent. The new roots keep the previous catalog, saved UI and queues isolated by character/build. Both legacy roots remain declared for evidence and rollback. Existing pending jobs carry their old route. An interrupted craft across reload needs a matched craft result and a carried-output checkpoint from the same active batch. Older jobs without the checkpoint stay in review until the player removes the unresolved job with its **X**.

Close the game before replacing source or restoring a backup. Prefer restoring the matching original addon source and retaining both SavedVariables roots. The older source reads its legacy roots. Work recorded after migration belongs to the new roots. For FluxUI rollback, restore the scoped owner runtime files from the dated checkpoint and retain the previous settings backup.

## References

| Reference | How it informed the design |
| --- | --- |
| Profession Flowchart 0.7.0, Photronix. All Rights Reserved. | Connected dependency cards, source and quantity labels, From my bags, Best picks and Sell or craft. FluxLogistics implements those behaviors with its own widgets and quantity-aware planner. No source or artwork was copied. [Project listing](https://www.curseforge.com/wow/addons/profession-flowchart) |
| Skillet 5.65, yossa and bsmorgan. Installed TOC declares GPL v3 or later. | Saved multi-item queue, groups, favorites, notes, prerequisite selection and contextual materials. The supplied `SkilletQueue.lua`, `RecipeGroups.lua`, `UI/ShoppingList.lua` and `UI/MerchantWindow.lua` were reviewed as behavioral references. FluxLogistics uses its own planner, widgets and FluxUI purchase service. [Source](https://github.com/b-morgan/Skillet) |
| Syndicator | Selected and read through the existing FluxUI backend. The project stays independently installed. [Source](https://github.com/Baganator/Syndicator) |
| Blizzard UI source mirror | Scoped signatures, XML ownership and native lifecycle contracts. See the exact pins in [client evidence](CLIENT_EVIDENCE.md). |

The first milestone omits fixed skill-up probabilities and hardcoded leveling routes. Market evidence uses publicly exposed provider methods. Native vendor sales and live merchant purchase bundles have distinct meanings.
