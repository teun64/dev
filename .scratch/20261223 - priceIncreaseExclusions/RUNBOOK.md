# Price increase 2027: exclusions (data adjustment) - NOT executed

Status 2026-12-23: analysis only (prod read-only). Nothing written to prod. Data update postponed to about 2027-01-09.

## Input
`/Users/teun/Downloads/Abo verhoging 2026.xlsx`, sheet "Werklijst per 2026", column Verhogen = `Nee`: 478 debtors.
Debtor 12127781 (Driebond Autolease B.V.) is 12241452 in prod (decided 12-23). `0000QmMv3AAF` = AVIS, a placeholder debtor number in prod (correct match).
Sheet "Gestapelde diensten" (357 `Nee`) is NOT used.

## Rules
- Products: Product2 record type `Subscription`, `Subscription25__Cost_Type__c` contains `RECURRING`.
- Platform (`System_Platform__c`): platform 1 = only products with a colour in the name (Azure, Black, Blue, Green, Grey, Navy, Orange, Red, White, Yellow; Carbon and Royal not counted), platform 5 (fleet) = all products.
- Candidates (new discounts) use colour only so far. Open: also apply the platform rule (fleet, +2,495 contracts).

## Numbers (prod, 2026-12-23)
- 478 debtors -> 478 accounts, no duplicates.
- Existing discounts after the rules: 956 on 235 accounts (947 platform 1, 9 platform 5). 54 already fixed price (45 + 9) -> **902 to set fixed price** on 226 accounts (894 active, 8 inactive in Preparation).
- 243 accounts without a discount (CSV 3). Candidate new discounts: 410 account/product pairs on 215 accounts (CSV 4): from qty 1 = 1, discount 1 = 0, isFixedPrice true. 8 pairs have more than one contract price (manual decision).
- Contracts involved (Activated + Closed): A (902 discounts) 7,816 (Activated 6,963 / Closed 853); B (243 accounts, colour) 4,334 (4,161 / 173); B2 fleet 2,495 (2,475 / 20); B3 other 180.
- Start 1-9 January (any year): A 158, B 102, B2 108.
- 482 of the 902 discounts have no Activated/Closed contract product (dormant).

## Flow behaviour found (prod flows retrieved 12-23)
- Price change: `Ctrl_PricebookEntryEditor` -> `Internal__e` (Action PriceAgreements) -> `pef_Internal` -> `afl_PricebookEntry_PriceAgreements`: sets BasePrice__c + Reset_Discount__c=true on active fixed-price discounts (same product, reseller, type). `rbu_Product_Discount` recalculates discounts so the effective price stays at the old price: d' = ((new-old)/new)*(1-d)+d. Customers at 0% are frozen automatically.
- Setting isFixedPrice__c=true: `rbu` sets Status=Preparation (-> IsActive=false) and `asf_Product_Discount_Approval_Start_trigger` starts an approval. Active discounts go inactive until approved.
- DO NOT skip it with Reset_Discount__c=true: `rbb` (order 101) sets BasePrice null->P, `rbu` (order 301) then sees Reset+BasePrice changed and computes with old price = 1 (BLANKVALUE) -> discounts above 90%.
- Percent heuristic in `rbu` (fDiscountNew1-4) and `rbb` (fFixedPrice1-4): |d|<=1 is read as a fraction. Legacy workaround for the old percent-field bug. No fixed-price record is in that range today; 6 non-fixed active records are (0.62, 0.38, -0.72, ...). To test in dev, then remove.

## Plan (agreed direction)
Two batches: (1) set isFixedPrice__c=true on the 902; (2) set Status back to Activated so IsActive follows. To check in dev first: does a pending approval lock Status; gap = 420 discounts in use are inactive (list price) between the batches. Alternative preferred: bypass in `rbu` via custom permission (cp_miSkipDiscountApproval), build + test in dev. Order: fixed price must be in place BEFORE the new list price is entered.

## Files
analyse.py, count902.py, count243.py, janstart.py and CSVs 1-5 in this folder (customer data, do not commit the CSVs).

## UPDATE 2026-12-23 (later): colour RED excluded for platform 1 (MiRed, MiRedPro, MiRedTacho, MiRedT ...)
Numbers above that depend on the colour rule are superseded by these (prod, read-only):
- Existing discounts kept: 844 (835 platform 1 + 9 platform 5) -> 54 already fixed -> **790 to set fixed price** on 216 accounts (784 active, 6 inactive in Preparation).
- Contracts for the 790 (Activated + Closed): **6,872** (Activated 6,121 / Closed 751). 361 discount pairs in use, 429 dormant.
- 253 accounts without a discount. Candidates (colour, no red): 308 pairs. Contracts: colour 2,626 (Activated 2,462 / Closed 164) on 133 accounts; fleet (platform 5) 2,495 on 28 accounts; other recurring (incl. red) 2,257 on 63 accounts.
- Start 1-9 January (any year), Activated + Closed: A 108 (94/14), B colour 36 (35/1), B2 fleet 108 (106/2).

## Decision 2026-12-23: values on every record in the update (A: 790 existing, B: 308 new)
- `ApprovalComments__c` (shown as "Justification" in the approval mail by rau_Product_Discount_Approval) = `Prevent price increase on January 1st`.
- `OwnerId` = Guy Mooyman, internal user 0051t000003C97tAAC (miSales, active). Not the community user with the same name (005Tx00000UDIc9IAH). To be confirmed by the user.
- Open: approvers (ApprovalSales__c / ApprovalFinance__c) not checked yet; changing OwnerId on the 790 existing records changes ownership/sharing, confirm.

## Decisions 2026-12-23 on the held-back records (batch 1 = all 790)
1. 2 records with 1% discount (Klok, Kuehne + Nagel, MiGreen 12 Months): included. WARNING: rbb reads d=1 as 100% (|d|<=1 heuristic) -> FixedPrice_1 would be 0.00. Verify step in batch1_execute.py flags FixedPrice<=0 or != BasePrice*(1-d); correct by hand BEFORE batch 2.
2. 8 FALK NEXUS (Activated, doApproval already true): doApproval=false first, then fixed price update, then doApproval=true again (starts the approval).
3. 6 Amstel Mobility (Preparation, open Leasetarief approval): get fixed price in batch 1, but are LEFT OUT of batch 2 (no activation).
Comment rule default: new text in front of the existing justification. Owner unchanged for now. Script: batch1_execute.py (dry run default, --execute after go).

## New field Product_Discount__c.FixedPriceUntil__c (Date, label "Fixed Price Until"), decided 2026-12-23
- Below Fixed Price on layout "Product Discount" and on rp_Product_Discount; FLS: System Administrator profile, miModifyAllData, miPriceAgreements (read+edit). Informational only, no automation.
- Value 2027-02-01, only on the records we adjust (batch 1 step 1 sets it together with isFixedPrice__c).
- Dev: deployed 12-23 (7 components). Prod: NOT deployed yet; needs explicit command. Deploy package prepared in the scratchpad (retrieved from prod, edited): layout/permission sets/flexipage differ between dev and prod, always edit each org's own retrieved copy. acc not retrieved yet.
- Rehearsal in dev (12-23): normal 30% records OK (fixed price = (1-d)*list price, price increase 10->10.50 gives d=33.33%, FP stays 7). The 1% record: FixedPrice_1 = 0 after fixed update (confirmed), and after a price increase its discount became 100 (confirmed). Fix by hand before batch 2 and remove the |d|<=1 heuristic. Approval start (doApproval=true) fails in dev: 'rau - Product Discount - Approval' unhandled fault (asf start flow not in dev), so the approval part can only be verified in prod/acc.

## Approval start analysed (2026-12-23, dev vs prod)
- Approval is NOT started by setting isFixedPrice__c. Step 1 only sets Status=Preparation (IsActive false), doApproval stays false (dev rehearsal). So for the 776 normal records no approval exists/starts; batch 2 (Status=Activated) is enough. ApprovalComments__c only shows as "Justification" in an approval mail if an approval is started.
- An approval is started by the screen flow `scr_Product_Discount_Approval_Start_Action` (user action, motivation required): it fills ApprovalSubmitter__c/ApprovalSales__c/ApprovalFinance__c from active Users with DefaultApproverSales__c / DefaultApproverFinance__c for the account's financial entity, then sets doApproval__c=true; `rau_Product_Discount_Approval` fires on that change. NL (entity 1) in prod: Sales Niels Boersma, Finance Jessica Hak (both active).
- Why dev faulted: those approver users are INACTIVE in dev, so a record had empty approver fields and rau failed on `ApprovalSales__r.Username`. Not a missing-flow problem (rau, rbb, rbu, afl identical dev/prod; dev has older `sfl_Product_Discount_Approval` instead of prod's `asf_..._Start_trigger`, caller not found, not on this path). Dev needs no change: for tests set the 3 approver fields to an active user.
- With approvers set, doApproval false->true in dev starts the approval: Status becomes `Sales`. Setting Status=Activated while it is pending is NOT blocked (no lock): record goes Activated + IsActive true. Unknown: what a later Approve/Reject of that pending approval does to Status/IsActive (prod FALK 8). FALK 8 and Amstel 6 have approvers filled already (14 records doApproval true).

## Decision 2026-12-23: FALK 8 approvals left alone
No doApproval__c toggle for FALK NEXUS: they just get isFixedPrice__c=true + FixedPriceUntil__c + comment in step 1 like the rest (Status goes to Preparation, existing approval flag untouched). They are part of batch 2 (Activated); only the 6 Amstel stay out. batch1_execute.py now has a single write step plus verify.

## PROD DEPLOY DONE 2026-12-23: FixedPriceUntil__c
Deployed to prod (validated first, then deployed; 6/6 components): field Product_Discount__c.FixedPriceUntil__c (Date, "Fixed Price Until"), layout "Product Discount", flexipage rp_Product_Discount, permission sets miModifyAllData + miPriceAgreements, Admin profile (field permission only). Verified live afterwards: layout and flexipage identical to the deployed files; both permission sets = before + exactly one new fieldPermissions block, rest identical. FLS rows: System Administrator, miModifyAllData, miPriceAgreements (read+edit); pg_miSysAdmins edit; archive integration sets read. No record has a value yet (batch 1 fills 2027-02-01). acc not deployed. Before/after retrievals in the scratchpad (r/fl/fld/prod_before_snapshot, prodafter).

## BATCH 1 EXECUTED in prod 2026-12-23 (step 1: isFixedPrice__c + FixedPriceUntil__c 2027-02-01 + comment on 790 records)
Result: 789 records now isFixedPrice=true, Status=Preparation, IsActive=false (waiting for batch 2). 1 record NOT fixed: a1fbR000003YtBdQAK Century Autogroep B.V., MiWhite (1 Month): still Activated/active, discount 50 intact; the date and comment were written but isFixedPrice stayed false (rbb flow reset it, cause not yet analysed; pricebook entry exists, 11 EUR Subscriptions). FixedPrice_1 = (1-d)*list price on all others. 27 records have 100% discount -> fixed price 0 (as intended by their discount). 2 records with d=1 (Klok a1f3W00000183zhQAA, Kuehne + Nagel a1f3W00000184JBQAY, both MiGreen 12M, base 10) got FixedPrice_1 = 0 (threshold bug) -> need manual FixedPrice_1__c=9.90 before activation. Bulk CSVs must use LF line endings (CRLF job fails). First attempt failed harmlessly (no data written, count 0).
Gap: 789 discounts inactive until batch 2 (batch2_execute.py, dry run default; holds back records failing the price check and the 6 Amstel).

Manual correction 2026-12-23 (approved): FixedPrice_1__c=9.90 on Klok a1f3W00000183zhQAA and Kuehne + Nagel a1f3W00000184JBQAY. Batch 2 dry run now: 783 to activate, Century held back, Amstel 6 skipped.

## BATCH 2 EXECUTED in prod 2026-12-23
Century record a1fbR000003YtBdQAK (price agreement on duplicate product FR.White.01 with no NL list price, unused) was deleted by the user. Batch 2: Status=Activated on 781 (script) + 2 (Klok, Kuehne + Nagel, set one by one after the manual FixedPrice_1=9.90) = 783 records, all now Activated/IsActive/isFixedPrice with FixedPriceUntil 2027-02-01. 6 Amstel Mobility records stay in Preparation (open Leasetarief approval). Still TO DO before the list price change: remove the |d|<=1 heuristic in rbb/rbu (the two 1% records would jump to 100%); fixed price must be in place BEFORE the new list price is entered (done now). Optional: candidates (B), owner Guy, acc deploy of FixedPriceUntil__c, update memory note numbers (790->789/783).

## THRESHOLD FIX in dev 2026-12-23 (prod NOT deployed)
Removed the |d|<=1 heuristic (percent fields store 5 for 5%, always /100) in: flows rbb_Product_Discount (fFixedPrice1-4), rbu_Product_Discount (fDiscountNew1-4), rbb_Opportunity_Product (4 discount formulas; fMargin heuristic left alone), asf_General_Get_Pricebook_Entry (4), scr_Opportunity_Configurator (4), and Apex Util_PriceCalculation (4 lines). Test fixture Test_Data.createProductDiscount used fractions (0.5/0.6/0.8/0.9) -> changed to 50/60/80/90. Ctrl_DealerShop already divided by 100 always (so Dealer Portal and flows disagreed for |d|<=1).
Dev test: d=1 -> FixedPrice 20.79 (was 0); d=0.5 -> 20.90; list price 21 -> 21.50: discount 1 -> 3.3023 and fixed price stays 20.79; restored 21 -> discount 1 again. Tests: Test_Util_PriceCalculation + Test_Ctrl_DealerShop 77/77 pass in dev.
Prod package: each org's own copy edited (dev is ahead of prod on scr_Opportunity_Configurator, Util_PriceCalculation, Test_Data): scratchpad r/thr/prod/p. Prod deploy = flows land as Draft (activate manually), needs explicit command + tests. DATA to decide before prod: 6 active non-fixed prod discounts with |d|<1 (0.62, 0.38, -0.72, -0.092, -0.141 ...): old flows read them as 62%/38%/-72%, Dealer Portal as 0.62%; after the fix flows read 0.62% too. Check Opportunity pricing of those 6 customers, and consider *100 if 62% was meant.

## Fraction-vs-percent data check + conversions (2026-12-23, prod)
11 prod discounts with |d|<=1. Order-line evidence (invoiced): Jachthaven MiBlue 1 -> 9.90 on list 10 (1%), Klok + Kuehne + Nagel MiGreen 12M 1 -> 118.80 per 12 months (1%): percent reading confirmed, matches the fix. ALD 0.38 / Leaseplan 0.62 (Rittenadministratie): terminated contracts at 8.02/8.00 on list 8.05 = percent. KUDO, IGT, Jachthaven MiRoyal Blue: no usage.
CONVERTED (user go): Porsche Centrum Gelderland Klasse 4 a1fbR0000024VLpQAM -0.0920436817472699 -> -9.204368174727; Klasse 5 a1fbR0000024VaLQAU -0.141226819 -> -14.1226819 (quotes at 710.92 / 800 rely on the fraction). Changing the discount set them Preparation/inactive, set back to Activated straight after (both active now). Before values in porsche_before.json.
Schaften Equipment Special Transport, Activation Fee (Fleet) a1fbR00000A6q9RQAR: 44 Activated contract products on Activated contracts (price 0) + 1 on a Closed contract -> has active contracts, discount KEPT (rule: only drop the discount when there is no active contract). Value stays 1 -> will read as 1% after the fix (new contracts would charge 9.90); set to 100 if the fee must stay free. OPEN.
Prod deploy of the threshold fix: still to do (flows land Draft, activate; Apex needs tests).

## THRESHOLD FIX DEPLOYED TO PROD 2026-12-23 (user go; Schaften updated manually by the user)
Validated (check-only, 0AfTx0000018l4PKAQ: 7/7, Test_Util_PriceCalculation passed, Util_PriceCalculation coverage 55/61 lines), then quick-deployed (0AfTx0000018l61KAA). Flows landed Draft and were activated at once via tooling FlowDefinition: asf_General_Get_Pricebook_Entry v5, rbb_Opportunity_Product v35, rbb_Product_Discount v2, rbu_Product_Discount v2, scr_Opportunity_Configurator v17. Previous active versions: 301bR00000488PWQAY, 301bR00000DqB38QAF, 301bR00000jfzopQAA, 301bR00000jfzoqQAA, 301bR00000DqB39QAF (rollback = activate those versions). Verified live: flow and class bodies equal the deployed files, no heuristic left; read-only Apex call getPricebookEntry for Klok and Kuehne + Nagel MiGreen 12M returns 9.90 (was 0).
Short window between the Apex going live and the flows being activated (about 1 minute). Dev vs prod differences kept: prod copies of scr_Opportunity_Configurator, Util_PriceCalculation, Test_Data were patched, not dev's.

## FixedPriceUntil__c deployed to acc 2026-12-23
acc's own layout, rp_Product_Discount, miModifyAllData, miPriceAgreements retrieved first (before copy in scratchpad r/fl/fld/acc_before), field + layout + flexipage + 2 permission sets + Admin profile deployed, verified after (see chat). dev, acc and prod now all have the field.

## FixedPriceUntil__c in acc: DONE 2026-12-23 (verified live == deployed, permission sets +1 block each). Candidates (B) prepared, not created: candidates_prepare.py -> candidate_create.csv (298 clean) + candidate_report.csv (10 flagged: 8 multiple contract prices, 2 contract price differs from list).

## Candidates held-back decisions 2026-12-23: MiWhite rows get no product discount (5 mixed + Uitzendwerk assumed); DLM (3 products) discount taken from the latest used (newest start date, Activated) contract product price; Avant Lease MiBlack-R 12M 32.2%. candidate_create.csv = 298 clean + 4. Not created in prod yet.

## Candidates CREATED in prod 2026-12-23 (user go): 302 records (298 + 4 discounted: DLM 48/60/72M 37.4/41.9/46.3%, Avant MiBlack-R 32.2%). Fixed prices verified (0 mismatches), FixedPriceUntil 2027-02-01, comment, owner Guy on all 302. Approvals started in tranches 3/100/100/99 via start_approvals.py (submitter Teun, Sales Niels Boersma, Finance Jessica Hak, doApproval=true): all at Status Sales, inactive until approved. IDs in candidate_created_ids.json.

## LATER: fleet products (platform 5, EuropeTrack NL) — marked 2026-12-23 (user)
Not part of the B batch (302 created). Open: ~2,495 fleet contract products on 28 accounts without a product discount (analysis in 4_/5_ CSVs and section 5). To do later: build the candidate list like B (price check vs list, mixed prices, discount where contract price differs), create fixed-price discounts with FixedPriceUntil 2027-02-01 + approval. Must be done BEFORE the new list price is entered.

## Owner change 2026-12-23 (user)
473 Product_Discount__c with FixedPriceUntil 2027-02-01 owned by Teun Rietman -> Jonas Maassen (0051t0000011zHZAAY). Pilot of 5, then rest; status/active/fixed price/approval flag unchanged on all 473 (checked against owner_change_before.json). Records owned by Guy (312 = the 302 new + 10 existing) and by others were not touched.
graphify update . run 2026-12-23 (17,442 nodes).

## Open at end of 2026-12-23
- 302 new + 6 Amstel approvals must be approved (Niels Boersma / Jessica Hak) before the new list price is entered.
- LATER: fleet products (platform 5).
- Decisions: I.G.T. Holding (-0.72), Uitzendwerk MiWhite (no discount now), owner of the 302 (Guy), Schaften fee done manually by user.
- Housekeeping: delete 4 dev test discounts on Test Dealer BV (optional).

## Decisions 2026-12-23 (user)
I.G.T. Holding (-0.72): leave as is. Uitzendwerk MiWhite: no discount. Owner of the 302 stays Guy. Dev test discounts on Test Dealer BV stay. New list price is entered on 2026-12-31: before that, check all FixedPriceUntil=2027-02-01 discounts are Activated/active (approvals done).

## Pricebook entry editor update (dev, 2026-12-23)
Confirmation dialog (old->new, %, count of active fixed price agreements via countAffectedPriceAgreements, warning on decrease or >10%), Cancel button (reset input), buttons disabled while saving, error cleared on edit, 50% max change guard in Apex (MAX_CHANGE_PERCENT), change log in Event_Log__c (Action ListPriceChange, JSON with old/new/count/user). Dev only; tests 5/5. NOT in acc/prod: deploy (LWC + 2 classes) before the 12-31 list price if wanted; prod has Event_Log__c with required GUID__c (Util_System.generateGUID must exist there) and the 50% guard would block a larger change.

Pricebook entry editor: guard raised to 80% (dev, tests 5/5), DEPLOYED to acc 2026-12-23 (3 components, tests 5/5); user does the manual test in acc on 2026-12-24. Prod after that if wanted.

Editor: dialog also warns about inactive fixed price agreements (Impact class: active/inactive; log has priceAgreementsNotActive). Dev + acc deployed 2026-12-24, tests 5/5. Dev check: MiBlack-R (Preparation agreement) active 0 / inactive 1; MiGreen active 1 / inactive 0.

## Pricebook entry editor DEPLOYED TO PROD 2026-12-24 (user go): validated 0AfTx0000018nUPKAY (3/3, tests 5/5), quick deployed 0AfTx0000018nW1KAI. Live check: Impact class, 80% guard, log, dialog + Cancel present. Prod copies before deploy matched repo except one lint comment. No prod price changed. Test agreements in acc (Moving Intelligence B.V., MiWhite active / MiGreen Preparation) left for the manual test.

Manual (key-user, Claude Docs) for the editor written 2026-12-24 with dev screenshots, see memory reference_list_price_update_manual. Finding: rp_PriceBookEntry is deployed in acc but not activated as PricebookEntry View page (dev and prod have it), so the editor is not visible in acc.

Acc: rp_PriceBookEntry activated as PricebookEntry View page (Large+Small) 2026-12-24 (user go): acc's own retrieved object file + the 2 actionOverrides from dev, deployed; re-retrieved and diffed: 16 added lines, 0 removed. Editor panel verified visible in acc (screenshot). Before copy in scratchpad r/pbeobj_acc_BEFORE.xml.

## 2026-12-24 Fleet dropped
Fleet accounts are not validated by the fleet team, so they are out of scope. Nothing was created in prod. Files fleet_*.csv are kept for reference only.

## 2026-12-24 MiWhite six
Created 6 MiWhite (12M) agreements in prod (5 at 0%, Uitzendwerk 18.1818%), fixed until 2027-02-01, owner Guy; approvals started (Sales). Files: miwhite_create.csv, miwhite_approvals.csv. Total waiting for approval now 314.
