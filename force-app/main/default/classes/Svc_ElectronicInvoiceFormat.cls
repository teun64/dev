/**
 * Electronic invoice format per Business Entity (Business_Entities__c.Electronic_Invoice_Format__c).
 *
 *  1. Entity -> Administration: only Peppol BIS 3.0 is copied to Subscription25__Administration__c
 *     .Subscription25__Electronic_Invoice_Format__c (the package then builds its own UBL). Every other
 *     value (None, Factur-X, XRechnung) clears it, so the package builds nothing and our own hybrid PDF
 *     (Include_CII_Hybrid_PDF__c) is the only e-invoice.
 *  2. Account default: on insert and on a record type change, Subscription25__Include_UBL_In_Email__c
 *     is set to true only for a B2B account whose entity (Account.Reseller_Name__c = Business_Entities__c.Reseller__c)
 *     is on Peppol BIS 3.0; otherwise false.
 */
public without sharing class Svc_ElectronicInvoiceFormat {
	public static final String PEPPOL = 'Peppol_BIS_3';
	public static final String B2B_RECORD_TYPE = 'B2B';

	// entity -> administration
	public static void syncToAdministrations(List<Business_Entities__c> entities, Map<Id, Business_Entities__c> oldMap) {
		Map<Id, String> formatByEntity = new Map<Id, String>();
		for (Business_Entities__c be : entities) {
			if (oldMap == null || be.Electronic_Invoice_Format__c != oldMap.get(be.Id).Electronic_Invoice_Format__c) {
				formatByEntity.put(be.Id, be.Electronic_Invoice_Format__c);
			}
		}
		if (formatByEntity.isEmpty()) {
			return;
		}
		List<Subscription25__Administration__c> toUpdate = new List<Subscription25__Administration__c>();
		for (Subscription25__Administration__c adm : [
			SELECT Id, Business_Entity__c, Subscription25__Electronic_Invoice_Format__c
			FROM Subscription25__Administration__c
			WHERE Business_Entity__c IN :formatByEntity.keySet()
			WITH SYSTEM_MODE
		]) {
			String wanted = (formatByEntity.get(adm.Business_Entity__c) == PEPPOL) ? PEPPOL : null;
			if (adm.Subscription25__Electronic_Invoice_Format__c != wanted) {
				toUpdate.add(new Subscription25__Administration__c(Id = adm.Id, Subscription25__Electronic_Invoice_Format__c = wanted));
			}
		}
		if (!toUpdate.isEmpty()) {
			Database.update(toUpdate, AccessLevel.SYSTEM_MODE);
		}
	}

	// account default (before insert / before update)
	public static void applyAccountDefaults(List<Account> accounts, Map<Id, Account> oldMap) {
		List<Account> todo = new List<Account>();
		List<Account> moved = new List<Account>(); // reseller (= entity) changed, record type did not
		for (Account acc : accounts) {
			if (oldMap == null || acc.RecordTypeId != oldMap.get(acc.Id).RecordTypeId) {
				todo.add(acc);
			} else if (acc.Reseller_Name__c != oldMap.get(acc.Id).Reseller_Name__c && acc.Subscription25__Include_UBL_In_Email__c == true) {
				moved.add(acc);
			}
		}
		if (todo.isEmpty() && moved.isEmpty()) {
			return;
		}
		Map<String, String> formatByReseller = new Map<String, String>();
		for (Business_Entities__c be : [SELECT Reseller__c, Electronic_Invoice_Format__c FROM Business_Entities__c WITH SYSTEM_MODE]) {
			formatByReseller.put(be.Reseller__c, be.Electronic_Invoice_Format__c);
		}
		// safe direction only: moving to an entity that is not on Peppol switches the UBL off; moving to a Peppol entity never switches it on
		for (Account acc : moved) {
			if (formatByReseller.get(acc.Reseller_Name__c) != PEPPOL) {
				acc.Subscription25__Include_UBL_In_Email__c = false;
			}
		}
		Map<Id, Schema.RecordTypeInfo> rtById = Schema.SObjectType.Account.getRecordTypeInfosById();
		for (Account acc : todo) {
			Schema.RecordTypeInfo rt = (acc.RecordTypeId == null) ? null : rtById.get(acc.RecordTypeId);
			Boolean isB2B = (rt != null && rt.getDeveloperName() == B2B_RECORD_TYPE);
			acc.Subscription25__Include_UBL_In_Email__c = isB2B && formatByReseller.get(acc.Reseller_Name__c) == PEPPOL;
		}
	}
}
