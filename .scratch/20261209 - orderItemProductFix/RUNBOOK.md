# Order item product fix after a product swap (2026-12-09)

## What happened
- 2026-11-18 13:3x: the user **Security Platform** changed `Subscription25__Product__c` on **333 contract products** (e.g. Beveiligingspakket Plus -> MiBlack). Visible in `Subscription25__Contract_Product__History` (field `Subscription25__Product__c`; two rows per change: names and ids).
- The older order items kept the OLD product, and most had no `Subscription25__Recurring_Order_Product__c` (331 of 333). Symptoms: a termination (Rest_UpsertContract, terminationId 3/4) set `Exclude_From_Corrections__c`, but **no credit (settlement) order** appeared.
- Related: the add-on contract products on the same contracts were `Closed` instead of `Terminated` (474 records, 330 contracts).
- Triggered by contract 00203287 (`8003W000000IF4XQAW`): terminate with partial credit gave no credit order. NOTE: the first explanation (unlinked ROP on that item) was NOT confirmed, the item had been linked by the time I re-checked. The credit simulation on the linked state was not repeated.

## Result (prod, 2026-12-09)
- List 1: 317 order items replaced (16 were already correct). Order totals, unit price, qty, gross unchanged; list price now the monthly NL list price; net amount filled on 91 items that had none.
- List 2: 474 contract products Closed -> Terminated, termination dates kept, no side effects.
- Backups in `data/BACKUP_*.csv`. New order items have new ids (old ids gone).
- Left as is: contract 00210172 (`8003W000000IGraQAG`) CP-112996 (Terminated, `Exclude_From_Corrections__c` false, no service end date: terminated CPs cannot be edited), and the already sent Live volgen credit (-19.42, credited from 12-08 instead of 11-19).

## When it happens again
1. **Find the swaps**: history query, `Field='Subscription25__Product__c' AND CreatedDate` on the day, by the user that did it. Script `1_history_and_orderitems.py` (old/new id via the rows where OldValue starts with `01t`).
2. **Use the chain, not a product-name match**: contract product -> `Subscription25__Recurring_Order__c` -> newest Order with that recurring order (by EffectiveDate) -> item that still has the old Product2Id -> target = the contract product's current product and the `Subscription25__Recurring_Order_Product__c` under that recurring order with the same product (`2_chain_via_recurring_order.py`). Review the CSV (Result = change / already correct, ambiguity notes).
3. **Dry run first** (anonymous Apex with `Savepoint` + `Database.rollback`; generators 3 / 4, chunks of ~100; the real generators roll the chunk back on ANY error or count mismatch).
4. **Real run** only after an explicit go. Make the backup CSV first (all fields of the old items).
5. **Verify live**: old items gone, new items have target product + ROP, orders Activated, totals unchanged.
6. Then set the add-on contract products Closed -> Terminated (generator 4), only when the user asks; keep each row's own termination date (if empty: use the swap/termination date agreed with the user).

## Gotchas learned
- `OrderItem.Product2Id` and `PricebookEntryId` are NOT updatable. `Subscription25__Product__c` update is blocked ("The product field can no longer be changed", package) even on a Draft order. Only way: replace the item.
- Replace recipe: order -> `Draft`; insert a clone of all createable fields with `PricebookEntryId` = entry of the new product in the ORDER's price book (2022 - NL - All - Subscriptions) and same currency; set `ListPrice` = that entry's `UnitPrice` (platform requires equal) and keep the old `UnitPrice`; set the recurring order product; delete the old item; order -> `Activated`. An order cannot be activated without items, so insert before delete.
- A Terminated contract product cannot be edited ("updates are not allowed", package). Closed -> Terminated (status only) is allowed and has no side effects (no corrections, contract and orders unchanged).
- Anonymous Apex: `AccessLevel.SYSTEM_MODE` is refused; `Rest_UpsertContract.handleAction` needs `RestContext.request` set (Logger), see `scripts/0_simulate_termination_rolled_back.apex`. Use the scratchpad for apex files and absolute paths in generators (a relative path wrote into the repo root once).
- Credit orders live on `Order.Contract__c` as `Type=Contract`, Draft or Activated, negative total; they are only created for items with a recurring order product link and for lines with status Ready/Activated/Closed and `Exclude_From_Corrections__c=false`.
- Quick credit check: credit = old amount x remaining days / term, monthly basis (e.g. 203.40, 16.95 a month, terminated 12-07 -> 109.74).
