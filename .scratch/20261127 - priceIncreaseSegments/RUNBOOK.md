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
