# Go-live Subscription25 2.79 (GoMeddo Subscription Management 2.79.0.1; was 2.78.0.1)

Status 2026-12-21: GoMeddo delivered 2.79.0.1 (package id 04tWU000000ZECzYAO), installed in dev + acc (checked via InstalledSubscriberPackage); prod is still on 2.77.0.1. Go live with 2.79, not 2.78 (2.78 has the Content-Length bug, fixed in 2.79 and retested OK in dev 2026-12-21, see 6b). Earlier status 2026-12-11: 2.78.0.1 in dev + acc. Steps A-C done in dev + acc, NOT in prod. Prod deploys only on explicit command.

## 1. Package
- [ ] Install 2.79.0.1 in prod (user, package id 04tWU000000ZECzYAO; the old 2.78 id was 04tWU000000YfyPYAS). Check after: package crons WAITING, admin flags unchanged, no failed jobs (as with 2.77, see `.scratch/20261125 - eInvoicingProd/RUNBOOK.md`).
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
Command (when told): `sf project deploy start -o prod -x ".scratch/20261211 - sub25_278/package.xml" --test-level RunSpecifiedTests --tests Test_Logger` (prod refuses NoTestRun; do NOT deploy the repo layouts/pages as they are, see the 2026-12-22 prod deploy note in section 4a).
After: open a Contract, Contract Product, Invoice, Administration and an Account (DE + NL) in prod and check the sections/dependency; check `00` is selectable for DE only.

### 4a. PROD DEPLOYED 2026-12-22 (after the 2.79.0.1 install, explicit command)
- 2.79.0.1 installed in prod 2026-12-22 ~15:50 UTC: crons all WAITING, package jobs ran fine, Exact_Authentication_Method empty (old auth).
- Snapshot of prod vs repo showed the repo layouts/pages are OLDER than prod for: Invoice layout (repo drops excludeButtons GenerateKnowledge + OpenSlackRecordChannel, makes Invoice Number editable), rp_Invoice (identifier change), rp_Administration (repo lacks Business_Entity__c, Country_Code__c, hideSlackAction). So the deploy was built from prod's own copies + ONLY the new field/section: layouts Administration (Exact Authentication Method), Contract Product (Suspend / Hold section), Invoice (Exact Invoice Number); flexipages rp_Administration, rp_Invoice. Contract layout, rp_Contract, GlobalValueSet Payment_Method, Account RTs and Opportunity RTs already matched prod (00 already live): not deployed.
- Then CustomField Account.Payment_Method_Contracts__c + Payment_Method_Opportunities__c (reseller dependency, source deploy, field level only). Only 3 accounts (reseller 5, value C) fall outside the allowed set; they keep the stored value.
- Both deploys RunSpecifiedTests Test_Logger 6/6. Live copies re-retrieved and equal to what was deployed; describe shows controller Reseller_Name__c on both fields.
- TO DO: sync the repo layouts/pages to prod's versions (retrieve) so the repo no longer carries the older ones.

## 5. Open
- **GoMeddo issue (2026-12-14), FIXED in 2.79.0.1 and retested OK in dev 2026-12-21: GS via Named Credential now posts to Exact (InsertInvoices = Success), see 6b.** Report ready: `GoMeddo_report_ContentLength.md` in this folder (sent to GoMeddo; 2.79.0.1 delivered 2026-12-21, retest passed in dev). Still to do: repeat in acc; prod GS only on explicit command.
- Existing prod Account values that become invalid under the dependency (e.g. NL accounts with a value not in the allowed set) stay as stored; they only block when edited in the UI.
- Decide whether to add Contract.On Hold next to the Suspend / Hold section.

## 6. Exact connections for prod go-live (dev+acc set up 2026-12-13; prod credentials created 2026-12-14)
Four Exact connections (see memory reference-exact-connections-four): TM = Account/Order sync, FI = finalize batch, RO = read-only open amounts (all three named on Business_Entities__c), GS = exclusively Subscription25 (named on the Administration, Named Credential field).

### 6a. Done 2026-12-14
- Prod: created authproviders FinSysRO_NL/DE/UK (Placeholder_Value key/secret: enter the real values in Setup) + ec_/nc_FinSysGS_* and ec_/nc_FinSysRO_* for NL/DE/UK (15 components). Prod GS auth providers left alone (not in repo, real key/secret). Principals NOT authenticated yet (acc and prod: user does this).
- RO external credentials: scope `read` instead of `read write` (dev, acc NL, prod NL/DE/UK). Commit d7227c9.
- GS named credentials: parameter AllowedManagedPackageNamespaces = Subscription25 (a managed-package callout fails with "couldn't access the endpoint" without it). Deployed dev, acc NL, prod NL/DE/UK. Commit ca4155a. Unmanaged Apex needs no entry (no namespace).
- Permission sets: ps_miFinancialSystem has GS principals NL/DE/UK in the repo and dev (commit ceb203d); acc got GS NL only (from acc's own copy). Prod ps_miFinancialSystem still has only TM_UK and FI_UK: extend FI/GS/RO/TM NL/DE/UK from prod's own retrieved copy (deploy replaces the whole set). Package jobs call Exact as the scheduling user, so that user needs the principals (pg_miSysAdmins now includes ps_miFinancialSystem in dev (commit 61eb7b2) and prod (deployed from prod's own copy)).
- Payment method dependency fix (valueSettings grouped, one block per value) deployed dev + acc, NOT prod (commit f483eab). Run before prod: describe/validFor check, see memory reference-dependent-picklist-valuesettings-grouping.

### 6b. RESOLVED in 2.79.0.1: GS via Named Credential failed on the Exact POST in 2.78 (found dev 2026-12-14)
- Administration Exact Authentication Method = Named Credential: Job_Synchronisation/Job_ExactQueue GETs (LookupByCode, RestCall) succeed, but Int_Exact_Action.InsertInvoices fails with "Content-Length header already present" (the package sets Content-Length itself; Salesforce rejects it on a named credential callout; reproduced in Apex). Not a permission/namespace problem; no named credential setting fixes it.
- Method = Default (old auth) on the NL Administration: same invoice synced (Alpha test invoice I-2612-00443893 COMPLETE, Exact order number 22369).
- **RETEST PASSED 2026-12-21 (dev, 2.79.0.1):** NL Administration on Named_Credential, invoice I-2508-00443691 (Jan Elbertsen, copied prod invoice) set to RESCHEDULE, Job_Synchronisation kicked 15:36 UTC: Administration_Log AL-367418..367422 all Success incl. Int_Exact_Action.InsertInvoices (AL-367422); invoice COMPLETE, Exact order number 22433. Notes: the first run (15:11) picked nothing up; a plain SCHEDULED copied invoice is not picked up, RESCHEDULE is. Job_ExactQueue cron log still shows Error without text (also on 12-14 when sync worked; not the Content-Length issue, not investigated). Remaining 67 Jan Elbertsen SCHEDULED invoices: setting Sync_State to NOT_APPLICABLE fails with a NullPointerException in the package BeforeUpdate trigger (Subscription25.Invoice_c), for Debit and Credit, via Apex and REST; all 67 have an Administration_Request_Queue; they stay SCHEDULED (harmless: not picked up). Still to do: repeat in acc, then decide prod.
- **acc GS check 2026-12-22:** acc has nc/ec_FinSysGS_NL/DE/UK. Acc Administrations set NL=Default, DE=Default, UK=Default (others empty). GET /Me on nc_FinSysGS_NL in acc = 200 but CurrentDivision 1946773 = PRODUCTION NL division (acc test division is 10006632). NL was briefly set to Named_Credential and reverted to Default right after: with Named_Credential any acc Job_Synchronisation would post acc test invoices into prod Exact. TO DO before the acc retest: re-authorize ec_FinSysGS_NL in acc with a user/division of the Exact test environment, probe GET /Me = 10006632, then NL = Named_Credential and repeat the dev retest (RESCHEDULE invoice, kick Job_Synchronisation, expect InsertInvoices Success). Check the same for GS DE/UK before putting those on Named_Credential.
- **prod GS principals 2026-12-22 (explicit command):** prod ps_miFinancialSystem now has ec_FinSysGS_NL/DE/UK principals (deployed from prod's own retrieved copy, only these 3 entries added, RunSpecifiedTests Test_Logger, 6/6 pass; live copy verified = same set). Principal np_FinSysGS_NL is authenticated (user sees 'Configured'). GET /Me on nc_FinSysGS_NL in prod = 200, division 1946773 (prod NL), Exact user 'FinancialSubs+1'. GS DE/UK principals granted but not yet probed/authenticated. Package still unused for GS in prod (prod on 2.77, Default). Prod NoTestRun is refused: use RunSpecifiedTests.
- (Old) status 2026-12-21 before the retest: GoMeddo released 2.79.0.1, installed in dev + acc. NOT YET RETESTED: set a SCHEDULED test invoice (dev, NL Administration on Named Credential) and run Job_Synchronisation; expect InsertInvoices = Success. Until that passes, GS stays on Default everywhere and prod GS stays untouched. (Was: OPEN at GoMeddo, report sent.)
- Earlier status: OPEN at GoMeddo. Report: `GoMeddo_report_ContentLength.md` (includes repro Apex and our own precedent: we fixed the same thing in Util_OAuth by removing the Content-Length header).
- Prod (2026-12-14): FI NL, TM NL and RO NL verified with the new keys (GET /Me = 200). GS in prod stays as it is until a new Sub25 version fixes the Content-Length bug; no GS change in prod before that.
- Decision (until the retest above): keep GS on Default in dev/acc/prod. Do NOT switch the prod Administration to Named Credential before the acc retest and your explicit go (report to GoMeddo with the log line + probe). FI/RO/TM named credentials are unaffected (own Apex).
- Memory: project-sub25-278-gs-content-length-bug.

### 6c. To do in prod (only on explicit command)
- [ ] Enter real key/secret on prod RO auth providers; authenticate principals GS and RO per country.
- [ ] Administration NL: stays on Default (see 6b). Currently prod NL Administration points at nc_FinSysTM_NL (check before changing).
- [ ] Business Entity NL: FinSys_RO__c = nc_FinSysRO_NL (value is the Named Credential name, not ap_...).
- [ ] ps_miFinancialSystem (system): FI+GS+RO+TM NL/DE/UK; ps_miFinancialOpenItems (user-facing): TM+RO NL/DE/UK (RO added, TM removed later). Deploy from prod's own retrieved copy.
- [ ] DE/UK GS and RO: decide per country when needed (dev GS DE/UK still placeholders).
- LATER (not now): Exact messages in the Salesforce communication feed (memory project-exact-messages-communication-feed).

### 6d. Test customers (dev only)
Masked NL Black.12 customers Alpha/Charlie/Echo (extId_1__c 91001/91003/91005) built with `.scratch/20261214 - testCustomers/create.apex` (memory project-sub25-test-customers-dev-2026-12-14). Findings: contract Current_End_Date__c rolls forward at insert and cannot be edited; deleting test accounts needs the Account contact lookups + Digital_Invoicing nulled first; the 68 Jan Elbertsen invoices (copied from prod) stay SCHEDULED (cannot be deleted: 275 orders + 1 payment; the Sync_State update NPE-s in bulk, a single invoice can be set to RESCHEDULE).

### 2026-12-24: 2.79.0.1 in prod, status check
- Prod Administrations NL/DE/UK on Exact_Authentication_Method = Named_Credential (nc_FinSysGS_<CC>) since 12-22. Check 12-24: all 418 invoices created since 12-22 are FINALIZED / COMPLETE; package log InsertInvoices Success 418, Error 1 (one debtor not yet in Exact, synced on retry); no Content-Length errors. The two debtors from 12-22 (12115183, 12119681) are in Exact now and their invoices COMPLETE.
- Daily noise unrelated to 2.79: GetOpenAmounts / GetPage HTTP 429 and "more open items than can be loaded in one run" at ~05:18 UTC (open-items card for DE/UK still has no RO principal); sync2Exact VAT errors (see financial runbook, VAT repair); finalize2Exact "automatische incasso without mandate"; RestUpsertContract "After the contract is signed, the product cannot be updated" (validation rule, ~407/day).
- Package UBL file format confirmed Peppol BIS 3.0 (see eInvoicing runbook). Acc stays on Default until ec_FinSysGS_NL is re-authorised against the test division (guard: vr_FinancialSystemProductionDivision).
