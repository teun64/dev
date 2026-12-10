# Buyer Reference (BT-10) + Buyer Reference Remark - rollout and data swap

Decided 2026-12-08. New fields `Buyer_Reference__c` and `Buyer_Reference_Remark__c` on Account AND Subscription25__Invoice__c.
The invoice copy is static: `rbu_Subscription25_Invoice_c` copies both from the account when the invoice becomes FINALIZED.
PDF (`Invoice.page`, `Ctrl_Invoice`) and e-invoice XML (`Svc_CIIInvoiceXmlBuilder`: BT-10 = Buyer Reference, BT-22 note = Remark) read ONLY the invoice.

Old fields, marked "- Delete" (remove at the END): Account.Cost_Center_invoicing__c, Account.Invoice_Payment_Remark__c,
Invoice.Cost_Center_invoicing__c, Invoice.Payment_Remark__c. `hasPaymentRemark__c` is kept (formula now on Buyer_Reference_Remark__c).

## State (2026-12-09)
- dev, acc, PROD: everything deployed incl. Buyer_Reference_Label__c (Account + Invoice, PDF shows "Label : Reference"; XML BT-10 = reference only).
- Prod order used: fields -> FLS (fls_grant.apex + fls_grant_label.apex, ~15 parents refused: permission set groups / integration profiles) -> DATA LOAD (accounts 94 ok; invoices 1,400 bulk + 851 via retry_single.py; bulk hits the package BeforeUpdate NPE, single REST updates mostly work) -> Apex+page (Odoo intake classes are NOT in prod: left out) -> layouts/pages/flows from prod's own copies, flows activated by hand (rbu v37, rac_Opportunity v10, scr_Invoice_Create_Credit v9).
- 7 prod invoices still not loaded (package NPE even one by one): 5 Strabag Rail Fahrleitungen (DE26706216, DE26707374, DE26708374, DE26709576, DE26710787) + 2 Manuel Guerreiro (NL25001013, NL26001011). They keep the old fields only, so a re-rendered PDF/XML shows no reference.
- Label split + normalised terms live in accounts_plan_reviewed.csv (Bestellnummer, Vereinbarungsnummer, Auftragsnummer, Referenznummer, Inkoopordernummer, Standort, LE, Vermerk, Bereich).
- Still to do: delete the 4 old fields at the very end (hasPaymentRemark__c stays); finalize flow never run end to end.

## Rollout order per org (acc first, then prod only on the user's explicit go)
1. Snapshot Invoice object settings: `bash .scratch/objectSettingsCheck/objsettings.sh snap <org> Subscription25__Invoice__c before`
2. Deploy the 4 new fields + the 5 old field files (label marks) + hasPaymentRemark__c (field files only, NO object file). Snap after + diff (only "count fields" may change).
3. FLS: `sf apex run -o <org> -f fls_grant.apex` (additive copy of the old fields' grants; do NOT deploy permission set files, a deploy replaces the whole set).
4. UI: retrieve the org's OWN copy of layouts Account-B2B, Account-B2C, Subscription25__Invoice__c-Invoice and flexipages rp_Account, rp_Invoice (they drift from the repo), swap the field names, deploy (see how in dev: mdapi dir deploy).
5. Apex + page + flows: Svc_CIIInvoiceXmlBuilder(+Test), Ctrl_Invoice, Ctrl_InvoicePrevious, Svc_OdooInvoiceIntake(+Test), Invoice.page, flows rbu_Subscription25_Invoice_c, rac_Opportunity, scr_Invoice_Create_Credit.
   Prod: tests = Test_Svc_CIIInvoiceXmlBuilder, Test_Ctrl_InvoiceRemarks, Test_Invoice, Test_Svc_OdooInvoiceIntake, Test_Controllers (2 tests in it fail for unrelated reasons: check first whether prod has the same). Prod flow deploys land as DRAFT: activate by hand.
6. Data swap (only after 1-5 are live in that org, and only on the user's go):
   `python3 -I build_plan.py <org>` (read-only) -> review `accounts_plan.csv` (rule/review columns), then load:
   `sf data update bulk -o <org> -s Account -f accounts_plan_load.csv -w 30` and the same for Subscription25__Invoice__c with invoices_plan.csv
   (load files = Id, Buyer_Reference__c, Buyer_Reference_Remark__c). Invoice updates can hit the known package BeforeUpdate NPE on a few prod invoices: expect failures, list them.
7. Check: Strabag accounts (BT-10 = the RC-KST code, remark = Leistungsempfänger text), a regenerated PDF, Mustang validation of a re-merged invoice (merge from the PLAIN pdf version, never from an already merged one: double factur-x.xml).
8. At the very end: delete the 4 old fields (and hasPaymentRemark__c stays).

## Dry run result (prod, 2026-12-08, read-only)
Accounts 94: 21 cost center -> Buyer Reference; 19 "Referenzcode/Kostenstelle <code> ..." split; 26 remarks that look like a purchase order (PO?) and 28 other remarks stay as remark only (review).
Invoices: 1,898 take their own frozen old copy, 360 take the planned account value.

## TO STATE IN THE MANUAL (decided 2026-12-10)
- XML rule: Buyer Reference (BT-10) is LEFT OUT of the e-invoice XML when BT-13 (order number: the invoice's own PO, else Buyer Order Reference) or BT-19 (Buyer Accounting Reference) is filled. BT-10 is optional in EN 16931.
- PUBLIC SECTOR EXCEPTION (to be written in the manual): German public bodies (XRechnung, Leitweg-ID) require BT-10. For such customers BT-10 must always be sent, so this suppression rule does not fit them. Not built yet; no such customer today as far as known. Needs a decision (e.g. an account flag) before the first public-sector customer is invoiced.
- PDF rule: the Referenz line shows BT-10, else BT-13, else BT-19, else empty. The label is no longer printed (Germany agreed to use the reference).
