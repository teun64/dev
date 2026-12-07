# Runbook: price-increase mailing, segment design (Marketing / Data Cloud)

Status: design + prod analysis, read-only. Nothing was changed in any org. Prod queried 2026-11-27.
Related: `.scratch/20261125 - marketingSegments/RUNBOOK.md` (inventory of the 35 existing segments).
Scope: contract-based mailing to the Main contact per Business Entity. Preferences stay out for now (service mail, not marketing).

## 1. Goal

Send a price-increase mail to the Main contact of every account with an active subscription, selected on the base product of the contract (`Product2.Base_Product_Reporting__c`, so MiBlack 12 and 24 months fall in one group `MiBlack`). Different mail per Business Entity, with generic blocks plus B2C / B2B blocks, and in B2B a split between no price agreement, fixed price and % discount.

## 2. Prod analysis (2026-11-27)

| Check | Result |
|---|---|
| Base product present on the contract lines? | `Contract.Base_Product__c` is one of the contract's own lines in 1,500 of 1,500 sampled activated contracts (1,499 with an Activated line). The base product is reliable as a selection key. |
| Contracts | Activated 163,644, Terminated 211,893, Closed 19,373, Ready 197. Every activated contract has a `Base_Product__c`. |
| Base product spread (activated) | MiBlack (12) 35,469; MiWhite (12) 25,548; All-in-one 16,355; Professional 11,909; MiRed (12) 10,414; MiGreen (12) 8,468; MiBlack-R (12) 5,412; MiWhite (1) 4,670; Enterprise 3,852; then a long tail (lifetime, monthly DD, add-on services). |
| `Base_Product_Reporting__c` | Formula on Product2: base product name (walks up to 3 `Base_Product__c` levels) cut at the first "(". MiBlack 1/12/24/36/48/60/84 months all give `MiBlack`. MiBlack-R is a separate group. Products without "(" (All-in-one, Professional) keep their full name. The field is on Product2 only, not on Contract. |
| Accounts with an activated contract | B2C 49,651; B2B 30,928. |
| Business Entity route | Contract -> `Subscription25__Administration__c` -> `Business_Entity__c`. Six administrations, one entity each: Netherlands, Belgium, France (echoes), Greece (G4S), Germany, United Kingdom. Country code does not separate them (Belgium, France, Greece all say NL). Do not use Account `Reseller_Name__c` as the entity key. |
| Main contact | 181,649 active ACRs with role Main. 172,885 of them are not anonymized, have an email, are not bounced and have not opted out of email. 80,076 Main ACRs sit on an account with an activated contract (not anonymized, email present, not bounced). |
| Gaps | 96 accounts with an activated contract have no active Main ACR (they cannot be mailed; list them for data cleanup). A few accounts have 2 Main ACRs; some contacts are Main on 2 accounts. |
| Anonymization | `Contact.Anonymized__c` = false on all 227,856 contacts, `Do_Anonymize__c` = false on all. The filter is still needed but removes nothing today. |
| Standard Individual | `Individual` has 0 records in prod and 0 contacts have `IndividualId`. The CRM Individual is not used. Data Cloud builds its own `UnifiedIndividual` (the existing preference segment uses it). |
| Price agreements | `Contract.Product_Discount__c` is set on 8,655 activated contracts, all of `Type__c` = Subscription. 1,042 are fixed price (`isFixedPrice__c` = true). The other 7,613 are non-fixed, but `Discount_percentage__c` is 0 or empty on all of them (0 contracts with a percentage above 0). The percentage may be held in the tier fields (`From_Discount_1..4__c` / `From_Quantity_1..4__c`) or in `Contract.HasPriceAgreement__c`. Needs a decision, see section 6. |
| Product_Discount__c in total | 47 active fixed-price rows, 4,300 active non-fixed rows (mostly Hardware / Dealers / Distributors, not relevant for contracts). |
| Footer data on Business Entity | Support_URL__c is only filled for Netherlands. Belgium, France, Germany, UK, Greece are empty. |
| Existing segments | 35 in prod (inventory file). Only 2 refresh on a schedule. Contract segments are static and have no preference or opt-out filter. `Product.Base_Product_Reporting__c` is already on the Data Cloud keep-list. |

## 3. Recommended build

### 3.1 Grain: one row per Main ACR (contact on account), not per person

A price increase belongs to a contract, a contract to an account, an account to one Business Entity. A person who is Main on two accounts of two entities must get two different mails. So the unit is the AccountContactRelation, not the Individual.

Do not use the standard CRM Individual (empty, and it would force one record per person). Use the Data Cloud route, but segment on the ACR/Contact level and carry `UnifiedIndividual` only for dedupe. In Data Cloud: segment on the Contact (or ACR) DMO, join Account and Contract, publish to the activation target with these attributes: Email, FirstName, Language, BusinessEntityId, AccountId, ContractId, BaseProductReporting, AudienceBlock, PriceAgreementType, ContactId. Dedupe in the send: key = Email + BusinessEntityId (one mail per address per entity).

### 3.2 Layers (reusable, built once)

1. `Base - Main contact eligible` (reusable): ACR active, role includes Main, Contact not anonymized (`Anonymized__c` false, `Do_Anonymize__c` false), Email present, not bounced (`IsEmailBounced` false). Role is a parameter: later swap Main for Invoice or Payment without touching the other layers. No preference filter for now (service mail).
2. `Entity - <BE>` x 6: nesting on layer 1 + Contract -> Administration -> Business Entity = X.
3. `Price increase - <family>`: layer 1 + Contract.Status = Activated + `Base_Product_Reporting__c` = family (MiBlack first; later MiBlack-R, MiWhite, ...). Nest per entity.
4. `Audience block` segments (mutually exclusive, so each contact lands in exactly one): `B2C`, `B2B - no price agreement`, `B2B - fixed price`, `B2B - % discount`.
5. The send combines family x entity x audience. Layers 1-4 stay reusable for the next increase.

Avoid the existing one-off pattern (many hand-built static `Contract - NL - ...` segments with no refresh). Set the new segments to a refresh interval or publish right before sending.

### 3.3 Fields to add (recommended, small)

- `Contract.Base_Product_Reporting__c` formula = `Base_Product__r.Base_Product_Reporting__c`. Saves a Contract -> Contract Product -> Product join in Data Cloud. Needs FLS (Admin profile + ps_), and has to be added to the Contract stream.
- Contract (or Account) `PriceAgreementType` formula: Fixed / Percentage / None, based on `Product_Discount__r.isFixedPrice__c` and the decision in section 6.
- Contract -> Administration -> Business Entity fields in the stream: `Subscription25__Administration__c`, `Administration.Business_Entity__c`, `Business_Entities__c` (Name, Business_Name, Address, CoC_Number, VAT_Number, Support_URL, Terms/Privacy).

### 3.4 Mail structure (blocks)

| Block | Used by | Content |
|---|---|---|
| H header | all | miemailheader 600px via letterhead rule (no inline header) |
| G1 greeting | all | name, language of contact |
| G2 announcement | all | what changes, from which date, why (placeholder text) |
| G3 contract list | all | product group, old and new price per period (merge from contract data) |
| C B2C | audience B2C | consumer language, cancellation / withdrawal rights text, VAT inclusive prices |
| B1 B2B base | all B2B | business language, prices excl. VAT, invoice date, contact person |
| B2 no agreement | B2B no price agreement | standard new price list applies |
| B3 fixed price | B2B fixed | the agreed fixed price stays until the end date / new fixed price offered |
| B4 % discount | B2B % | agreed discount % is kept on the new list price, show resulting price |
| F footer | all | service footer from Business Entity: legal name, address, CoC, VAT, managing directors (DE), support URL, terms and privacy, and the link to the preference centre with the personal token |

Footer follows the service-mail standard footer (`.scratch/20261120 - serviceEmailFooter/RUNBOOK.md`). Marketing Cloud does not read the Lightning templates, so the footer values come from the Business Entity as send attributes and the block is rebuilt once in Marketing Cloud content blocks (one per entity).

## 4. Steps (when approved)

1. Confirm the price rules (section 6) and the new prices per family.
2. Dev/acc: add `Contract.Base_Product_Reporting__c` and the price-agreement formula. Deploy to prod with explicit command only.
3. Data Cloud: add the Contract fields and Administration/Business Entity to the streams (update the keep-list in the inventory runbook).
4. Build layer 1, then layers 2-4 as nested segments. Check counts against section 2 (target for MiBlack, entity NL, Main ACR eligible: compare against the SOQL count).
5. Build the 10 blocks per entity in Marketing Cloud; render previews for NL B2C, NL B2B x3 and one DE / UK mail.
6. Test send to internal addresses (acc test data only, never real customers). Check the footer, the preference link and the dedupe.
7. Prod send in waves per entity, after approval.

## 5. SOQL used for the prod checks (repeat)

```
SELECT COUNT(Id) FROM AccountContactRelation WHERE IsActive=true AND Roles INCLUDES ('Main')
  AND Contact.Anonymized__c=false AND Contact.Email!=null AND Contact.IsEmailBounced=false AND Contact.HasOptedOutOfEmail=false
SELECT Base_Product__r.Name, COUNT(Id) FROM Contract WHERE Status='Activated' GROUP BY Base_Product__r.Name
SELECT Id, Base_Product__c, (SELECT Subscription25__Product__c, Subscription25__Status__c FROM Subscription25__Contract_Products__r)
  FROM Contract WHERE Status='Activated' AND Base_Product__c != null LIMIT 1500
SELECT COUNT(Id) FROM Contract WHERE Status='Activated' AND Product_Discount__r.isFixedPrice__c=true
SELECT Name, Business_Entity__r.Name, Country_Code__c FROM Subscription25__Administration__c
```
`Base_Product_Reporting__c` is a formula and cannot be used in GROUP BY, so group on `Base_Product__r.Name` and map the names.

## 6. Open decisions

1. % discount: `Discount_percentage__c` is empty or 0 on all 7,613 non-fixed agreements. Where does the % live (tier fields, `HasPriceAgreement__c`, price on the contract line)? Until answered, the B2B split can only reliably separate fixed price (1,042) from the rest.
2. Terminology: MiBlack 12/24 months are one group `MiBlack`; MiBlack-R is a separate group. Should the R variant get the same mail?
3. Contacts who are Main on two accounts get two mails (one per entity or contract). Accept, or collapse to one mail per address per entity?
4. Role is Main for now. 96 accounts with an activated contract have no Main ACR: skip, or fall back to Invoice role?
5. Support URL only exists for NL. Fill it for BE / FR / DE / UK / GR before those entities are mailed, or use a plain contact line.
6. Marketing Cloud: confirm it is Marketing Cloud Engagement (journey/email studio) fed by the Data Cloud segment activation, as the existing segments suggest.

## 7. Revision 2026-11-27 (scope narrowed): Activated + Closed, reseller NL, product list with price increase

Scope given by the user: contracts with Status Activated or Closed (Terminated and Ready are out), `Contract.Reseller__c` = 1 (formula `TEXT(Subscription25__Administration__r.Reseller__c)`, so this is the Administration / Business Entity NL), platforms 1 (security) and 5 (fleet). Only the product groups flagged Yes in the list below get the increase (the amount was cut off in the message: "50 cents or p...", to be confirmed).

Yes groups, platform 1 (security): MiBlack, MiBlack-R, MiBlue, MiGreen, MiGrey, MiOrange, MiOrange-R, MiRoyal Blue, MiWhite, MiYellow.
Yes groups, platform 5 (fleet): All-in-one, Live volgen, Rapportage Fiscaal, Rapportages uitgebreid, Tachograaf Only download service.
No (not in scope, among others): MiRed (all variants), MiWhite-R, MiWhite MiRetreever, Horizon, Otto, all Beveiligingspakket / Mi6-Mi13 Peilzender / lease / SIM / temperature / tacho card hotel products.

Prod counts for this scope:

| Check | Count |
|---|---|
| Contracts (Activated + Closed, reseller 1, Yes groups) | 109,025 (reseller 1 total Activated + Closed: 131,665) |
| Distinct accounts | 63,023 (B2C 35,430, B2B 27,593) |
| Main ACRs eligible (active, Main, not anonymized, email, not bounced) | 62,689; 61,499 when also excluding opted-out |
| Accounts in scope without an eligible Main contact | 335 (cannot be mailed, list for cleanup) |
| Contracts with a price agreement (`Product_Discount__c` set) | 7,539 (same as `HasPriceAgreement__c` = true) |
| of which fixed price (`isFixedPrice__c`) | 2,216 |
| B2B contracts with agreement, not fixed | 5,249 |
| Contracts where the discount sits in tier fields (`From_Discount_1__c` > 0) | 6,749 |
| Contracts with `Discount_percentage__c` > 0 | 0 |

Answer to open decision 1: the percentage discount is stored in the tier fields `From_Quantity_n__c` / `From_Discount_n__c` (volume tiers), not in `Discount_percentage__c`. The B4 block therefore needs the tier that applies to the contract quantity; compute the resulting new price in the data (formula or batch) instead of mailing the raw percentage. Fixed price uses `FixedPrice_n__c`.

Consequences for the design:
- Segment on Contract status Activated + Closed (closed contracts still bill / still get the price list), key `Contract.Reseller__c` = 1, product `Base_Product__r.Base_Product_Reporting__c` in the Yes list. The Yes list belongs in a Custom Metadata / table (group, platform, increase), not hard-coded in segments, so the next round only changes data.
- Platform is a second axis: platform 1 and 5 contacts can see different text (security vs fleet). A contact with contracts in both gets one mail with both blocks (one mail per email + entity; the contract list block repeats per contract).
- The price per contract (old, new) should be computed once in a field or a data extension (new price = old + 0.50 or percentage, rule to confirm), so the mail only merges values.
- Open: "50 cents or p..." (percentage?) per group; whether the increase is per contract line or per base product price; effective date.

## 8. Decisions 2026-11-27 and legal notes

- Increase = 50 cents (assumed per month, excl. VAT), effective 2027-01-01. Same amount for all Yes groups.
- Mail structure: one mail per contact and entity, one row per `Base_Product_Reporting__c` group (contract-level data extension: ContactId, Entity, Group, Platform, OldPrice, NewPrice, AgreementType; loop in the mail). Fallback if too complex: one send per group.
- No withdrawal right text in the mail (increase is in the terms). Block C is replaced by a reference to the price-change clause in the terms.
- Main-role fix done in prod 2026-11-27: 33 relations got Main (plan `assign_main_plan.csv`, old roles for rollback); the other 3 were fixed manually. 
- After sales list: `aftersales_check_list.csv` (305 accounts: 298 bounced, 1 no email, 6 no Main role that appeared after the fix, so run the same rule on them if wanted).
- Legal points to confirm (not legal advice): specific clause plus termination right for consumers; notice period before 2027-01-01; fixed price agreements (2,216) normally cannot be raised unilaterally; contract notice vs marketing opt-out (about 1,200 contacts); Closed contracts still billing.

## 9. Revision: merged agreement block, prices excl. VAT, per year

- Blocks B3 (fixed price) and B4 (% discount) are merged into one B3 "price agreement". Audience layer 4 now has three segments: B2C, B2B standard, B2B price agreement (`Contract.Product_Discount__c` set, 7,539 contracts). Fixed vs percentage stays as a data column (`isFixedPrice__c`) for the price calculation, not for the text.
- B2B prices are shown excl. VAT, B2C incl. VAT (consumer). Every contract row shows price per month and per year (month x 12) for both the current and the new price.
- Open: whether the +0.50 applies to agreement contracts, and the B3 text depends on that.

## 10. Price rule (decided 2026-11-27)

- Increase per month, excl. VAT, effective 2027-01-01: no `Product_Discount__c` -> 0.50. With agreement and `isFixedPrice__c` = true -> no increase (contract gets no row; 2,216 contracts). With agreement, not fixed -> 0.50 x (1 - `From_Discount_1__c` / 100) (tier 1, `From_Quantity_1__c` is 1 on all sampled rows; percent units, e.g. 14.57 = 14.57%). New price = old + increase, rounded to cents; yearly = monthly x 12.
- Prod counts (Activated + Closed, NL, Yes groups): 101,508 contracts without agreement, 5,323 non-fixed agreement (1,221 with tier-1 discount empty or 0, so full 0.50), 2,216 fixed. Accounts with an increase 63,035; mailable Main ACRs with an increase 62,731; accounts with only fixed contracts 1 (no mail).
- Open: negative tier-1 discounts (e.g. -1.91, would exceed 0.50), quantity above 1 (per line or per unit).
- Implementation: compute `NewPrice`/`Increase` per contract line in the contract-level data extension (formula or batch), not in the mail. Fixed lines excluded from the DE.

## 11. Checks on base product line and negative discounts (prod 2026-11-27)

- Negative tier-1 discounts: 120 contracts, all `Product_Discount__c.Type__c` = Subscription -> follow the formula (increase slightly above 0.50). Empty or 0 tier 1 (1,221) -> full 0.50.
- Base product line: `Subscription25__Contract_Product__c` is the master. In scope, 106,897 lines have `Product2.isBaseService__c` = true: all with `Parent__c` null, none with quantity above 1, no contract with two base lines. Rule: increase on the line where `Subscription25__Product__c` = `Contract.Base_Product__c` (one per contract). Line status Activated on Activated contracts; Closed contracts have no Activated line (4,678 of 4,739 have a base line in another status), so for Closed contracts take the line regardless of status.
- Exceptions: about 2,150 contracts have no line with the base flag although their one line is the contract base product (Tachograaf Upgrade download service 918, Upgrade Rapportages/Live -> Alles-in-een about 580, combination_boxlease about 350, others). Default = increase applies; to be confirmed. Note: their reporting group comes from the product's own `Base_Product__c` chain, not from the product name.

## 12. Final base-line rule

- Decision 2026-11-27: only contracts with a Contract Product whose `Product2.isBaseService__c` = true get the increase. The ~2,150 contracts without a flagged line (Tachograaf Upgrade download service, Upgrade ... Alles-in-een, boxlease, others) get none. Product2 is NOT changed.
- Final audience (Activated + Closed, reseller NL, Yes groups, flagged base line, not fixed price): 104,682 contracts, 62,985 accounts (B2C 35,435, B2B 27,550), 62,681 mailable Main ACRs on 62,680 accounts. Data extension rows = flagged base lines of these contracts only.
- Exported with `sf data export bulk` (a plain `sf data query` stops at 50,000 rows).

## 13. Legal check against the terms (24-07-2023), not legal advice

Source: `Downloads/2023 07 24 Algemene voorwaarden van Moving Intelligence BV (1).pdf`.
- Art. VI.2: pass-through of price-raising factors (taxes, foreign network prices, suppliers), capped at 10% of the price in force; above 10% the customer may dissolve. Annual indexation only when the contract runs longer than 12 months, no index named.
- In scope (flagged base lines, not fixed): 79,538 contracts are 12-month, 2,128 are 1-month, about 3,190 longer than 12 months, 19,913 have no term in the product name (All-in-one, Live volgen, Rapportage etc.). So indexation covers few contracts; the cost pass-through is the main basis and the mail must state the cost reason.
- 10% cap: 0.50 is above 10% for prices below 5.00. About 1,430 lines (MiWhite 60 months 965, MiWhite 48 months 179, MiWhite 12 months 113, MiGreen 12 months 84, others) exceed it (list price, no agreement approximation). Either cap at 10% or name the dissolution right in the mail. Check that `Subscription25__Price__c` is the monthly price.
- Art. VI.5: inform as soon as possible, no minimum period (art. XIX 30 days is for changes to the terms). Send early; ~5 weeks before 2027-01-01 if sent first week of December.
- Art. XXVI.2: consumer can terminate any time with one month notice; contracts of a year or longer accepted after the first year. Mention in B2C mail. Biggest risk: consumers in the first year of a 12-month contract. Clause vagueness for consumers (unfair-terms rules) is for legal to judge.
- Art. VI.1: prices excl. VAT unless stated; fixed written prices bind, which matches "fixed price = no increase".
- Art. I.p: e-mail is written communication.
- Check which version of the terms applies to older contracts.
- Mail text B2C block now cites art. VI lid 2 and art. XXVI lid 2.

## 14. Lines above the 10% cap, by agreement type (prod 2026-11-27, export of all flagged base lines)

- Corrects section 13: the earlier 1,432 lines used the list price without the discount. With the agreed formula (0.50, or 0.50 x (1 - From_Discount_1 / 100) for non-fixed agreements) 659 lines exceed 10% of `Subscription25__Price__c`: 626 B2B standard, 32 B2C standard, 1 B2B agreement.
- Fixed price (2,216 lines, no increase): 1,601 of them cost under 5.00 but get no increase, so none of the 659 is a fixed-price contract.
- Agreement % lines with price under 5.00: 774 (762 B2B, 12 B2C). The discount cuts the increase below 10% for all but 1, assuming `Subscription25__Price__c` is the price the customer pays (Price_Percentage is 100 on the samples). If the price is the list price before discount, more agreement lines exceed 10%; check how Price and Price_Percentage relate.

## 15. Decisions after the legal check (2026-11-27)

- Lines above 10% of the current price (659): the mail row gets block D, naming the right to dissolve (art. VI.2). Switch `ShowDissolution` per row in the contract data extension, so it can be removed or replaced by a 10% cap later.
- `Subscription25__Price__c` is the current price including discount, excluding VAT (user). So the formula 0.50 x (1 - discount) is applied on a net price and the 10% test is increase / price. B2C mails must show prices incl. VAT: price x 1.21 for NL (check the VAT rate per product), B2B excl. VAT.
- There is no `Contract.Base_Product_Reporting__c` field (user confirmed): the segments need it created (formula on `Base_Product__r.Base_Product_Reporting__c`) or the join Contract -> Product2.

## 16. Contract.Base_Product_Reporting__c built (dev + acc, 2026-11-27)
- Formula `Base_Product__r.Base_Product_Reporting__c` (Text), file `force-app/main/default/objects/Contract/fields/Base_Product_Reporting__c.field-meta.xml`.
- Deployed to dev (0Afbd00000CEXzhCAH) and acc (0AfG500000Tn0HVKAZ); Admin profile read access via partial deploy. Not in prod (needs an explicit command). Other profiles/permission sets: grant per org copy if segments are built by other users.

## 17. VAT source, 10% basis, open items (2026-11-30)
- **VAT for B2C prices:** take the rate from `Subscription25__Administration__c.VAT_Rate_Default__c` (lookup to `Subscription25__VATRate__c`, field `Subscription25__VAT_Percentage__c`). Prod: NL 21, BE 21, DE 19, UK 20, FR 20, GR 24. Replaces the "x 1.21 for all" assumption. B2C shown price = price x (1 + rate/100); the 10% ratio is unaffected by VAT.
- **Terms basis (art. VI.2):** "10% van de alsdan geldende prijs" = the price in force at that time, which is the price the customer pays now (art. VI.1: prices are excl. VAT, bound by the agreement). That is `Subscription25__Price__c` (net of discount), not the list price. Use the discount-scaled increase against that price.
- **Counts (base lines in the increase audience, fixed price excluded):**
  - Price < EUR 5: 1,764 lines (B2B 806 no agreement + 895 with agreement; B2C 36 + 27). For agreement lines the increase is scaled by the discount, so the ratio stays near 0.5 / list price; they mostly stay under 10%.
  - Increase > 10% of the current price: **659 lines** = 626 B2B + 32 B2C without agreement, 1 B2B with agreement. (One base line per contract, so 659 contracts.)
  - **332 lines have price 0** (free base line). They would get +0.50 (infinite %). Decide: exclude them or treat them as dissolution-right rows. Not decided.
- **To do (marked):** (1) legal sign-off on consumer clause, notice timing, older terms, Closed contracts, opted-out contacts; (2) Support URL for BE/DE/UK/FR/GR entities (only NL filled).

## 18. Decision: zero-price lines excluded (2026-11-30)
The 332 base lines with Subscription25__Price__c = 0 get no increase. Audience: 104,682 - 332 = 104,350 contracts (account and mailable-contact counts can drop slightly where such a contract was an account's only increase line; recount in the build). Segment rule: Subscription25__Price__c > 0 on the base line.

## 19. CORRECTION: price agreements are matched on ProductDiscountKey__c (2026-11-30)
- User spotted that list prices are all above EUR 5, so low prices must come from a Product_Discount__c. Cause: I used `Contract.Product_Discount__c`, which is empty on ~6,900 in-scope contracts that nevertheless have an agreement. The authoritative link is `Contract.ProductDiscountKey__c` = Account Id (15) + Base_Product__c (15) = `Product_Discount__c.Compound_Key__c` (18+18, cut to 15+15). Prices follow the agreement (e.g. fixed price 4.32 equals the line price).
- Rule: use the lookup if filled, else the key match (PriceAgreementType__c = Subscriptions, IsActive__c, Status__c = Activated). Fixed price -> no increase; else 0.50 x (1 - From_Discount_1__c/100).
- New counts (base lines of the earlier audience, 176 contracts not found in the current in-scope export are ignored): 727 more fixed-price excluded; 330 zero-price excluded; increase on 103,450 contracts = 95,157 standard + 5,163 (lookup) + 3,130 (key) discount agreements.
- **Above 10% of the current price: 26 lines (8 accounts, all B2B)**, not 659: add-on products like Live volgen, Beperkt live volgen, Rapportage Fiscaal, All-in-one (EUR 1.95-4.95) and one MiWhite 36 months with discount. CSV `over10pct_customers.csv` regenerated (8 accounts).
- Supersedes the 659 / 626 / 32 figures in sections 14, 15, 17 and the account counts in 12 (62,985 accounts, 62,681 mailable): accounts and Main contacts must be recounted with this rule before the build.
- Build rule: the contract-level data extension must resolve the agreement via the key, not the lookup.

## 20. Recount with the corrected rule (2026-11-30)
- 103,450 contracts get an increase, on **62,881 accounts (35,384 B2C, 27,497 B2B)**.
- Mailable Main (active ACR with Main role, not anonymized, email filled, not bounced): 62,574 accounts, **62,575 ACRs**, 62,456 distinct email addresses (dedupe on email + entity in the send).
- Same method on the old rule gives 62,899 accounts / 62,592 ACRs (earlier figures 62,985 / 62,681 included ~176 contracts that are not in today's export), so the differences are small. About 307 accounts have no mailable Main (after-sales list needs a refresh with the corrected audience).

## 21. Build: data streams, permission set, extension, segments, test (2026-11-30)

### 21.1 What I could and could not do
- Data Cloud object/stream creation is UI-only for me: the Data Stream Connect API is read-only usable in prod (GET works) and not enabled in acc ("FUNCTIONALITY_NOT_ENABLED", memory note), so **the stream, DMO and segment steps are done in prod by you** (steps below). Nothing in prod was changed by me for this section.
- Prepared and validated (dry run in acc + prod, no deploy): the permission set (21.3).

### 21.2 Check of the prod streams (sync user = "Platform Integration User", cloud@...)
All CRM streams are ACTIVE with import SUCCESS: Account_Home, Contact_Home, AccountContactRelation_Home, Contract_Home, Product2_Home, Product_Discount__c_Home, Asset_Home. Contract_Home errors on other streams (VoiceCall, VideoCall...) are the old UPDATE_FAILED ones and not relevant.

| Needed for the mailing | In prod stream today | Action |
|---|---|---|
| Contract: Id, AccountId, Status, Base_Product__c, Reseller__c, Subscription25__Administration__c, ProductDiscountKey__c, Product_Discount__c, hasPriceAgreement__c, System_Platform__c, ContractNumber, StartDate, ContractTerm | all present in Contract_Home | none |
| Contract.Base_Product_Reporting__c (new, prod 2026-11-27) | NOT in Contract_Home | add field to stream |
| Product2: Base_Product_Reporting__c, isBaseService__c, Name | present in Product2_Home | none |
| Product_Discount__c: Account__c, Product__c, Compound_Key__c, isFixedPrice__c, From_Discount_1__c, PriceAgreementType__c, IsActive__c, Status__c | stream has only 15 system fields (Id, Name, audit) | add the 8 fields (FLS now in ps_miDataCloudIntegration, 21.3) |
| Line price: Subscription25__Contract_Product__c (Contract, Product, Price, Price_Percentage, Parent__c, Is_Base_Service__c, Status) | NO stream | **new stream** |
| VAT: Subscription25__Administration__c (Reseller__c, Business_Entity__c, VAT_Rate_Default__c) and Subscription25__VATRate__c (Subscription25__VAT_Percentage__c) | NO stream (Contract_Home only has the Administration id) | **new streams** |
| Business_Entities__c (Reseller__c, Business_Name__c, Support_URL__c, Terms/Privacy URL, Language_Default__c) | NO stream | **new stream** |
| ACR.Roles (Main role) | ACR_Home has only AccountId, ContactId, IsActive, MarketingAccountEligible__c (no Roles) | add Roles to ACR_Home, or segment on MarketingAccountEligible__c if it is the Main/Marketing flag (check formula; it was changed in the working tree) |
| Contact: Email, IsEmailBounced, HasOptedOutOfEmail, Language__c, Name | present | none |
| Contact.Anonymized__c, Do_Anonymize__c | not in Contact_Home | add (FLS in 21.3) |
| Account: Name, RecordType (B2C/B2B), isBusiness__c | present | none |

Keep-list (§3 of the 20261125 runbook) stays: do not trim the fields listed there.

### 21.3 Permission set `ps_miDataCloudIntegration` (assigned to Platform Integration User) — prepared, not deployed
The sync user already has object read (View All) on Account, Contact, Contract, Product2, Contract_Product, Administration, VATRate and Business_Entities via `sfdc_a360_sfcrm_data_extract`; so only field grants were missing. The repo copy now adds read-only FLS for: Contract.Base_Product_Reporting__c; Contract_Product (Product, Parent__c, Status, Is_Base_Service__c, End_Date__c); VATRate.Active; Business_Entities (Business_Name, Support_URL, Terms_Conditions_URL, Privacy_Policy_URL, Language_Default, VAT_Rate_Default); Contact.Anonymized__c and Do_Anonymize__c. Required fields (Price, Price_Percentage, Quantity, Start_Date, VAT_Percentage, Business_Entities.Reseller__c, Administration.Reseller__c) cannot get FLS and are readable anyway. Dry run: acc and prod Succeeded (dev fails on a missing Product_Discount__c.FixedPrice_5__c, older drift). Deploy to prod only on your command; the Product_Discount__c grants were already there.

### 21.4 Steps in prod (Data Cloud setup, you check each)
1. Deploy the permission set first (otherwise new fields stay empty).
2. Contract_Home: add `Base_Product_Reporting__c`. Product_Discount__c_Home: add the 8 fields (21.2). Contact_Home: add `Anonymized__c`. ACR_Home: add `Roles` (if selectable).
3. New CRM streams (Salesforce CRM connector `SalesforceDotCom_Home`, category Other, upsert): `Subscription25__Contract_Product__c` (fields in 21.2), `Subscription25__Administration__c`, `Subscription25__VATRate__c`, `Business_Entities__c`.
4. DMO mapping: use custom DMOs (mapping to standard Contract/Product is not needed). Relationships: Contract.Id -> ContractProduct.Contract; ContractProduct.Product -> Product2.Id; Contract.Administration -> Administration.Id -> BusinessEntity.Id and VATRate.Id; Contract.AccountId -> Account.Id; ACR.AccountId/ContactId.
5. Wait for the first full refresh, then reconcile counts with the SOQL figures (21.7). Do not build segments before they match.

### 21.5 Contract-level data extension (Calculated Insight, one row per contract) — SQL draft, untested
Grain: one row per Contract with a base-service line. Needs DMO names from step 4 (replace the `__dlm` names). Reseller '1' = NL; the entity key stays `Reseller__c` so other entities reuse the same insight.
```sql
SELECT c.Id__c            AS contract_id,
       c.AccountId__c     AS account_id,
       a.Reseller_c__c    AS reseller,
       p.Base_Product_Reporting_c__c AS product_group,
       c.System_Platform_c__c        AS platform,
       cp.Subscription25_Price_c__c  AS price_old,
       CASE WHEN d.isFixedPrice_c__c = true THEN 0
            ELSE 0.50 * (1 - COALESCE(d.From_Discount_1_c__c,0)/100) END AS increase,
       CASE WHEN d.Id__c IS NULL THEN 'none' WHEN d.isFixedPrice_c__c THEN 'fixed' ELSE 'discount' END AS agreement,
       v.Subscription25_VAT_Percentage_c__c AS vat_pct
FROM Contract_Home__dlm c
JOIN Administration__dlm a ON a.Id__c = c.Subscription25_Administration_c__c
JOIN VATRate__dlm v        ON v.Id__c = a.VAT_Rate_Default_c__c
JOIN Product2_Home__dlm p  ON p.Id__c = c.Base_Product_c__c
JOIN ContractProduct__dlm cp ON cp.Contract__c = c.Id__c AND cp.Is_Base_Service_c__c = true
LEFT JOIN Product_Discount__dlm d
  ON LEFT(d.Compound_Key_c__c,15) || SUBSTR(d.Compound_Key_c__c,19,15) = c.ProductDiscountKey_c__c
 AND d.PriceAgreementType_c__c = 'Subscriptions' AND d.IsActive_c__c = true AND d.Status_c__c = 'Activated'
WHERE c.Status__c IN ('Activated','Closed')
  AND p.Base_Product_Reporting_c__c IN (<Yes groups of section 7>)
  AND cp.Subscription25_Price_c__c > 0
```
Derived in the segment/mail: price_new = price_old + increase; show_dissolution = increase / price_old > 0.10; B2C display price = price x (1 + vat_pct/100). Fixed price rows have increase 0 and are filtered out of the audience (`increase > 0`). Use the lookup `Product_Discount__c` first, the key second (section 19); in the SQL a COALESCE of both joins is needed if the lookup is filled and the key is not.

### 21.6 Segments (UnifiedIndividual -> contact per account, role as parameter)
Layers as in the artifact: (1) eligible Main contact via ACR (Main role, active, not anonymized, email, not bounced), (2) entity (Reseller), (3) audience via Account type: B2C, B2B standard (agreement = none), B2B price agreement (agreement = discount). Send grain = contact + entity; the mail merges the rows of the insight (one row per product group, per month and per year, B2B excl. VAT, B2C incl. VAT), block D shown per row with show_dissolution.

### 21.7 Reconciliation numbers (live data, recheck on the day)
103,450 contracts with an increase; 62,881 accounts (35,384 B2C, 27,497 B2B); 62,575 mailable Main ACRs (62,456 distinct emails); 26 rows with block D (8 accounts, B2B); 307 accounts without mailable Main (after-sales list).

### 21.8 Test send
Mail blocks and the NL example are in the artifact (Mail blocks + Example mail). Build the NL mail in Marketing Cloud Growth in prod (the acc org has no Data Cloud streams, so segments cannot be built there). Test sends go only to internal addresses via the builder's test-send; no segment publish, no journey, no activation until you give an explicit send command.

### 21.9 Done 2026-11-30
- `ps_miDataCloudIntegration` deployed to prod (deploy 0AfTx0000016lbZKAQ): field read for the new Contract field, Contract_Product, VATRate, Business_Entities and Contact anonymization fields.
- Subscription25 package license: the "Platform Integration User" (the Data Cloud CRM sync user) already holds it (UserPackageLicense). The pool is 31 of 31 used, so a new or different sync user could not get one without freeing a license. Contract_Home already streams Subscription25__ fields, which fits.

## 22. Contract-level SQL on the real DMOs (2026-11-30)
File: `price_increase_contracts.sql` (one row per contract, tested read-only with the Data Cloud SQL API in prod).
- DMOs used: `ssot__Contract__dlm` (Administration__c, Base_Product_Reporting__c, ProductDiscountKey__c, Status__c, System_Platform__c, Account_ID__c), `Administration__dlm`, `Business_Entities__dlm`, `VATRate__dlm`, `Contract_Product__dlm`, `ssot__Product__dlm` (`Base_Service__c` = Product2.isBaseService__c), `ssot__Account__dlm` (IsBusiness__c), `Product_Discount_Home__dlm`.
- Base line must use the **product** flag (`ssot__Product__dlm.Base_Service__c`), not the line flag `Contract_Product.Is_Base_Service__c`: the "Upgrade ... -> Alles-in-een" lines have the line flag true but the product flag false (otherwise 717 extra dissolution rows).
- Result (live, 30 Nov): 103,536 rows, 62,930 accounts (B2B 27,519, B2C 35,411), 26 dissolution rows; Salesforce-side reconciliation was 103,450 / 62,881 / 26. Remaining gap (86 contracts) comes from agreements linked through `Contract.Product_Discount__c` whose record is not Activated/active (the DMO has no lookup field; key match only) plus data drift since the morning. Closing it: map `Product_Discount_c` from Contract_Home to a custom DMO field and use lookup first, key second.
- A Calculated Insight cannot return one row per contract (insights aggregate). Use a **Batch Data Transform** (SQL) that writes a data lake object, map it to a custom DMO `Price_Increase_Contract`, and base the segments on that.

## 23. Segments instead of a row-level table (2026-11-30)
**Why:** the Batch Data Transform could not be created (no SQL option in the UI, API field name for the SQL unknown, docs not reachable). Fallback: NL segments per product group, split into Standard and Agreement. The agreement block in the mail is shown for the Agreement version only.

### 23.1 Root cause of the failing discount match
- `Product_Discount.Compound_Key__c` is 18+18 characters; `Contract.ProductDiscountKey__c` was 15+15 (`AccountId + Base_Product__c`). Earlier "keys match" was an unverified assumption.
- Fix: formula is now `CASESAFEID(AccountId) + CASESAFEID(Base_Product__c)` (36 chars) in prod (user), dev and acc (field-only deploy, `-m CustomField:Contract.ProductDiscountKey__c`). Contract_Home full refresh in prod afterwards: all 395,360 DMO rows are 36 chars, 54,834 contracts match a discount directly. Do not commit or deploy the untracked `Contract.object-meta.xml` that `sf retrieve` creates (a partial CustomObject deploy resets the top level).
- The SQL file can now join `c.ProductDiscountKey__c = d.Compound_Key__c` without SUBSTR (not yet edited).
- Formula changes do not touch LastModifiedDate, so only a full refresh re-reads them. Full refresh: `POST /ssot/data-streams/<name>/actions/run {"runMode":"FULL"}` (Contract_Home, Product_Discount_c_Home). The `DataStream` SOQL object shows the real status (the API lags).

### 23.2 Segment design
- Segments: `Contract_NL_Price_Increase_<group>` (Standard) and `..._<group>_Agreement`. Groups: MiWhite, MiBlack, MiBlackR, MiGreen, MiOrange, MiOrangeR, MiYellow, All_in_one, Live_volgen, Rapportage_Fiscaal, Rapportages_uitgebreid (+ Fleet, not checked).
- Agreement: non-fixed active agreement, From_Discount_1 > 0. Discount conditions must sit in the SAME container as the Contract status and product conditions (separate containers are evaluated independently).
- Standard: no active fixed-price agreement and no active discount > 0, both on the segment's own product group. 0% discounts count as Standard. Fixed price = no increase, in neither segment.
- No "Basic: Product Updates Opted-in" condition (contractual notice; legal sign-off pending).
- Rules work per person over all contracts. An exclusion without the product-group condition removes the person if any other product has a fixed price (example: VMS Machines, Wolfshaar, Van Es are missing from MiYellow Agreement because of fixed MiWhite/MiBlack).
- Publish: `POST /ssot/segments/<marketSegmentId>/actions/publish` body `{}` (the apiName path returns NOT_FOUND). Compare `lastModifiedDate` with `lastPublishedEndDateTime`; counts can be previews before a publish.

### 23.3 Status 2026-11-30 (members vs SQL)
- Agreement: 0 = 0 for All-in-one, Live volgen, Rapportage Fiscaal, Rapportages uitgebreid (correct, no non-fixed agreements there). MiYellow Agreement 1 vs 4 expected.
- Standard (all groups): exclusion is only `IsActive__c = true`. All-in-one 1,713 vs 1,719; Live volgen 175 vs 176; Rapportage Fiscaal 737 vs 739; Rapportages uitgebreid 196 vs 199; MiWhite 22,126 vs 21,915 expected.
- Remaining small gaps (1-6) are probably the include rule: it still has Active_Contract_Products >= 1 and no Price > 0 / base-service condition.

### 23.4 To do
1. Agreement exclusion: add `Product.Base_Product_Reporting__c = <group>` to the fixed-price exclusion in every Agreement segment; republish; MiYellow Agreement should reach 4.
2. Standard exclusion: two OR rules, each with the product-group condition: (A) IsActive and isFixedPrice, (B) IsActive and From_Discount_1 > 0; republish; recheck against the SQL.
3. Legal sign-off; Support URL for non-NL entities; draft the NL agreement-block text.
4. The row-level Batch Data Transform stays open (needed for per-row agreement blocks in one mail).

## 24. LATER (not now): price book and fixed-price agreements (2026-12-01)
Parked for after the mailing; nothing is built or changed for this.
1. **Price book:** adjust the price component on the Price Book Entry (PricebookEntry) of the in-scope products so that new contracts and orders use the price from 2027-01-01 (+0.50 per month excl. VAT).
2. **Fixed-price agreements:** check which Product Discounts have `isFixedPrice__c` = true (mostly subscriptions) together with a discount percentage (`From_Discount_1__c`) of 0. These customers get no increase through the mailing, so their agreement no longer matches the new list price.
3. **Compensation:** for those agreements, once the list price increases, set a discount percentage that compensates the increase, so the customer keeps the agreed fixed price. Decide the formula first (for example discount = increase / new price, rounded), whether it applies to all fixed-price agreements or only those on in-scope product groups, and how it is applied (data change on Product_Discount__c or a rule in the pricing).
4. **Check before doing it:** list the affected agreements per product group (count, accounts, current price vs new price), confirm with Sales and Finance, test in acc first, and only change prod on an explicit command.
5. **Link with the mailing:** the segments treat fixed price as no increase and no mail. If these agreements get a discount percentage later, they would qualify for the Agreement segment, so remove or flag the fixed-price flag logic in the same change, or the mailing audience changes.

## 25. Bounces, Fallout campaigns and cases for the mailing (2026-12-04/05)
**Goal:** every contact whose price-increase mail bounced is traceable, gets one follow-up case, and the mail is resent to the invoice contact (Fallback).

### 25.1 Process (live in dev + prod; acc since 12-05)
- Marketing bounces are read from Data Cloud (`ssot__EmailEngagement__dlm` -> `ssot__BulkEmailMessage__dlm` -> Campaign) by `Batch_MarketingBounceSync` (Day step 110, lookback 3 days). The contact gets `Email_Error_*` (Source Marketing, Type, Date, Address, Reference, Campaign). First error stays; a changed address clears it and closes the case.
- The batch has two stages: the Subscription25 framework writes its job record before start, and Salesforce then refuses the Data Cloud query (ExternalObjectException). Stage 1 fetches in execute (needs `Database.AllowsCallouts`), stage 2 processes. Manual backfill: `Database.executeBatch(new Batch_MarketingBounceSync(45), 100)`.
- **Fallout campaigns:** on the main campaign `Collect_Fallout__c = true` (set on "20271130 - Price Increase"). Bounced members are added to "<campaign> - Fallout", same structure (parent + one child per product); link in `Campaign.Fallout_Campaign__c`, so renaming is safe. Code: `Svc_CampaignFallout`.
- **Cases:** `Batch_FalloutCases` creates one "Email error Marketing: <email> (<account> - <contact>)" case per Fallout contact (queue Case - Invoicing (NL)), listing the missed campaigns. Reuses `Svc_EmailErrorCase.ensureCase` (one open case per contact).

### 25.2 Prod run (2026-12-04/05)
- Backfill 45 days: 643 bounced contacts found, 627 stamped Marketing; about 604 members in the Fallout structure (MiBlack 282, MiWhite 208, MiBlack-R 38, MiGreen 28, All-in-one 15, Rapportage Fiscaal 12, Live Volgen 1).
- The two orphan campaigns (MiBlackR - Agreement, MiWhite AGREEMENT) were put under the main campaign.
- Not collected: the 39 bounces of "MiRed to MiRedPro" (its main campaign is not switched on).
- Cases: test on 10 (MI00448779-88), then the rest: 592 "Email error Marketing" cases in total, no stamped Fallout contact left without a case. 592 < 627 because only contacts with a Fallout membership get a case.
- Parent campaign is still named "20271130 - Price Increase - Fallout"; rename to "2027 Price Increases - Fallout" if wanted.

### 25.3 Fallback (resend to the invoice contacts), LIVE in prod 2026-12-07
- Built: `CampaignMember.Original_Contact__c` (field + FLS), `Svc_CampaignFallout.fallbackFailed` (called from `Batch_MarketingBounceSync`): a bounce on a "<name> - Fallback" campaign comments the follow-up case of the original contact (once, idempotent). The original contact is already in Fallout from its first bounce.
- Loaded in prod: parent "2027 Price Increases - Fallback" (701Tx000014qo17IAA), 10 children "<original campaign> - Fallback", 125 members, 0 failed. MiBlack 45, MiWhite 35, MiGreen 16, MiBlack-R 12, All-in-one 6, MiBlack - Agreement 4, MiWhite AGREEMENT 3, MiBlackR - Agreement 2, MiOrangeR - Agreement 1, MiYellow 1. Rapportage Fiscaal skipped. Script: scratchpad `fb_load.apex` (not committed).
- Marketing builds and sends the mails (Monday 12-07). Original plan below:
- Campaigns "2027 Price Increases - Fallback" per product, 125 members (124 invoice contacts, 2 need two mails, Rapportage Fiscaal excluded), one wave; Marketing sends (Monday 12-07).
- Member links to the original Main contact (`CampaignMember.Original_Contact__c`, not built yet). A bounce on a Fallback mail puts the original Main contact in Fallout and gives that contact a case.
- Candidate lists: `bounce_resend_candidates_20261203.csv`, `resend_invoice_contacts_20261203.csv`.

### 25.4 Open
- Open count: "489" earlier vs 473 (469 C + 4 E) found; unresolved.
- Verify the first nightly Day runs (110/111) and real `EmailMessage.IsBounced`.
- Backlog of old "Invoice delivery failure" cases in prod: DONE 2026-12-07 (test on 10, then the rest of the 109 contacts): 91 cases kept (renamed "Email error Invoice: ...", contact stamped Invoice + follow-up case), 683 merged (status Merged + comment), 112 solved (address no longer bounces), 1,165 error invoices linked via Email_Failure_Case__c. 0 old-subject cases left open. Not covered: 155 contacts with ERROR invoices but no old case (get a case on the next failure). Script: scratchpad `backlog/consolidate.apex`.
