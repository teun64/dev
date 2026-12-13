# Go-live Subscription25 2.78 (GoMeddo Subscription Management 2.78.0.1)

Status 2026-12-11: package 2.78.0.1 installed in dev + acc; prod is on 2.77.0.1. Steps A-C done in dev + acc, NOT in prod. Prod deploys only on explicit command.

## 1. Package
- [ ] Install 2.78.0.1 in prod (user, package id 04tWU000000YfyPYAS). Check after: package crons WAITING, admin flags unchanged, no failed jobs (as with 2.77, see `.scratch/20261125 - eInvoicingProd/RUNBOOK.md`).
- [ ] Watch the first nightly batch (Exact finalize/number path not verified on 2.77/2.78).

## 2. New package fields in 2.78 (not on any layout before; compared dev vs prod 2.77)
| Object | Field | Placement (dev+acc) |
|---|---|---|
| Contract | Hold Start Date, Hold End Date, Order Behaviour After Hold, Should Update On Hold (read-only) | new section "Suspend / Hold" after Dates & Terms, layout + rp_Contract |
| Contract Product | Ended By Hold, Termination Date Before Hold, Original Contract Product | new section "Suspend / Hold" after Dates & Terms (layout; rp_Contract_Product shows the layout, no page change) |
| Invoice | Exact Invoice Number (read-only) | under Invoice Number, layout + rp_Invoice |
| Administration | Exact Authentication Method | above Named Credential, layout + rp_Administration |

Not placed (still on no layout): Contract.On Hold and the other older package fields (list in scratchpad compare, ask if wanted).

## 3. Payment method DE `00` + reseller dependency (done dev + acc 2026-12-11)
- Global value set `Payment_Method`: value `00` "Free of charge (DE)" (already in prod; dev/acc got it from prod, same order after `C`).
- Record types: `00` added to Account B2B/B2C (Payment_Method_Contracts__c, Payment_Method_Opportunities__c) and to Payment_Method__c on the 4 Opportunity record types (Standard, Insurance, Webshop, Framework_Agreement). Opportunity RT files in the repo are minimal (header + Payment_Method__c only) on purpose: the full RT would change other picklists.
- Account.Payment_Method_Contracts__c / _Opportunities__c are now dependent on Account.Reseller_Name__c. Allowed values = values used in prod accounts per reseller (query 2026-12-11), DE (5) gets `00` instead of `C`. Reseller 0/None: no values. Default formulas unchanged (an unallowed default may not apply in the UI, e.g. FR).

## 4. Deploy (acc done 2026-12-11; prod: on explicit command only)
Manifest: `package.xml` in this folder. Order: (1) GlobalValueSet, (2) the rest (record types, fields, layouts, flexipages).
Before prod:
- [ ] Retrieve prod snapshot of the 4 layouts + 3 pages + the Account/Opportunity record types and diff vs repo (acc differed from dev: Contract layout lacked ProductDiscountKey__c + Slack button exclusion, Invoice layout Invoice Number editable; deploying overwrites prod with the repo version).
- [ ] Check `ProductDiscountKey__c` exists in prod (Contract layout references it).
- [ ] Prod record types: Account B2B/B2C picklist lists must still contain the same other values (deploy only changes the two payment picklists).
- [ ] Package 2.78 must be installed first (the new fields must exist).
Command (when told): `sf project deploy start -o prod -x ".scratch/20261211 - sub25_278/package.xml" --test-level NoTestRun` (check the layout/flexipage/object deploy limits of prod; no flows involved).
After: open a Contract, Contract Product, Invoice, Administration and an Account (DE + NL) in prod and check the sections/dependency; check `00` is selectable for DE only.

## 5. Open
- Existing prod Account values that become invalid under the dependency (e.g. NL accounts with a value not in the allowed set) stay as stored; they only block when edited in the UI.
- Decide whether to add Contract.On Hold next to the Suspend / Hold section.

## 6. Exact connections for prod go-live (dev+acc set up 2026-12-13, prod NOT yet)
Four Exact connections (see memory reference-exact-connections-four): TM = Account/Order sync, FI = finalize batch, RO = read-only open amounts (all three named on Business_Entities__c), GS = exclusively Subscription25 (named on the Administration, Named Credential field).
Prod state: nc/ec for FI, TM exist (NL/DE/UK); auth providers FinSysGS_NL/DE/UK exist (keep, not in repo); NO ec_/nc_FinSysGS_* and NO FinSysRO_* in prod.
To do in prod (only on explicit command):
- [ ] Create ec_FinSysGS_<NL|DE|UK> + nc_FinSysGS_<NL|DE|UK> (repo files; modelled on FI, auth provider = existing prod FinSysGS_*). Do NOT deploy the repo authproviders FinSysGS_* to prod: they hold Placeholder_Value and would overwrite the real key/secret.
- [ ] Create FinSysRO_NL auth provider + ec_/nc_FinSysRO_NL (RO already exists in dev/acc; auth provider in repo has Placeholder_Value, enter the prod RO key/secret in Setup after the deploy). Authenticate the principals (GS and RO) per country.
- [ ] Administration NL: Named Credential = nc_FinSysGS_NL and Exact Authentication Method = Named Credential (dev+acc done for NL only). The package's Exact calls break until the GS principal is authenticated: authenticate first, then switch the Administration fields. Currently prod NL Administration points at nc_FinSysTM_NL (check before changing).
- [ ] Business Entity NL: FinSys_RO__c = nc_FinSysRO_NL (value is the Named Credential name, not ap_...).
- [ ] ps_miFinancialOpenItems: RO principal ec_FinSysRO_NL-np_FinSysRO_NL (deployed dev+acc; deploy from prod's own retrieved copy, a permission set deploy replaces the whole set). Add DE/UK principals when RO is used there.
- [ ] DE/UK GS and RO: not done anywhere except dev GS DE/UK (placeholders), decide per country when needed.
- LATER (not now): Exact messages in the Salesforce communication feed (memory project-exact-messages-communication-feed).
