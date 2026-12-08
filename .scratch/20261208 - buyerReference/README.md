# Buyer Reference (BT-10) + Buyer Reference Remark - rollout and data swap

Decided 2026-12-08. New fields `Buyer_Reference__c` and `Buyer_Reference_Remark__c` on Account AND Subscription25__Invoice__c.
The invoice copy is static: `rbu_Subscription25_Invoice_c` copies both from the account when the invoice becomes FINALIZED.
PDF (`Invoice.page`, `Ctrl_Invoice`) and e-invoice XML (`Svc_CIIInvoiceXmlBuilder`: BT-10 = Buyer Reference, BT-22 note = Remark) read ONLY the invoice.

Old fields, marked "- Delete" (remove at the END): Account.Cost_Center_invoicing__c, Account.Invoice_Payment_Remark__c,
Invoice.Cost_Center_invoicing__c, Invoice.Payment_Remark__c. `hasPaymentRemark__c` is kept (formula now on Buyer_Reference_Remark__c).

## State
- dev: everything deployed (fields, FLS, flows, Apex, page, layouts, flexipages). Related tests pass (31 of 33; the 2 failing are unrelated Test_Controllers tests).
- acc / prod: NOT deployed yet.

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
