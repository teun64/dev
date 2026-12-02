/**
 * 20261202 TRi Releases invoices whose finalize in the financial system is parked in the retry back-off: the attempt counter
 * and the next attempt are cleared, so the next Minut run (Batch_FinancialSystemFinalizeInvoices) picks them up again.
 * Used by the quick action on the invoice (flow scr_Invoice_Release_Finalize) and the list view button (page InvoiceFinalizeRelease).
 * It does not fix the cause (no mandate, no layout, ...): an invoice that fails again is parked again.
 */
public without sharing class Inv_FinancialSystemFinalizeRelease {
	public class Request {
		@InvocableVariable(label='Invoice Id' required=true)
		public Id invoiceId;
	}

	public class Response {
		@InvocableVariable(label='Success')
		public Boolean success;
		@InvocableVariable(label='Message')
		public String message;
	}

	/** Stuck = synced, has an Exact order, still without number / finalized flag, and has failed attempts. */
	public static List<Subscription25__Invoice__c> stuck(Set<Id> invoiceIds) {
		return [
			SELECT Id FROM Subscription25__Invoice__c
			WHERE Id IN :invoiceIds
				AND Subscription25__Sync_State__c = 'COMPLETE'
				AND Subscription25__Exact_Order_Number__c != null
				AND (Subscription25__Finalized_In_Exact__c = false OR Subscription25__Invoice_Number__c = null)
				AND FinSysFinalizeAttempts__c > 0
			WITH SYSTEM_MODE
		];
	}

	/** @return number of invoices released */
	public static Integer release(Set<Id> invoiceIds) {
		List<Subscription25__Invoice__c> upd = new List<Subscription25__Invoice__c>();
		for (Subscription25__Invoice__c inv : stuck(invoiceIds)) {
			upd.add(new Subscription25__Invoice__c(Id = inv.Id, FinSysFinalizeAttempts__c = 0, FinSysFinalizeNextAttempt__c = null));
		}
		if (!upd.isEmpty()) {
			Util_FinancialSystem_Invoice.saveInvoices(upd);
		}
		return upd.size();
	}

	@InvocableMethod(label='Release Invoice Finalize' description='Clears the retry back-off so the finalize batch picks the invoice up again' category='FinancialSystem')
	public static List<Response> releaseInvoices(List<Request> requests) {
		List<Response> responses = new List<Response>();
		for (Request req : requests) {
			Integer n = release(new Set<Id>{ req.invoiceId });
			Response res = new Response();
			res.success = n > 0;
			res.message = n > 0
				? 'The invoice is released and is finalized within a few minutes (next Minut run).'
				: 'Nothing to release: this invoice is not stuck.';
			responses.add(res);
		}
		return responses;
	}
}
