// One follow-up Case per contact whose email address fails (Contact.Email_Error_*), instead of one Case per failed invoice.
// - Invoice failures: flow rau_Subscription25_Invoice_c_Email_Error calls invoiceFailed; the contact is stamped (source Invoice) and gets the case.
// - Bounced Salesforce mails (Svc_EmailBounce) call ensureCase for the stamped contacts.
// - Marketing bounces (Svc_MarketingBounce) only flag the contact, no case.
// Rules: an open case is reused (more invoices link to it); a closed case is reopened when the same address fails again
// (contact error older than the close date); a newer error (other address) opens a new case; when the address is fixed the error is cleared
// and the open case is closed (closeFor, called by Batch_MarketingBounceSync). Our own errors (whatId, mail limit) never create a case.
public with sharing class Svc_EmailErrorCase {

	private static final AccessLevel RUNNING_MODE = AccessLevel.SYSTEM_MODE;
	private static final String QUEUE_BASE = 'gqCaseInvoicing';
	@TestVisible private static final List<String> OWN_ERRORS = new List<String>{ 'whatId', 'Invalid entity type', 'Email limit exceeded' };

	public class Request {
		@InvocableVariable(required=true) public Id invoiceId;
	}

	public class Result {
		@InvocableVariable public Id invoiceId;
		@InvocableVariable public Id caseId;
	}

	@InvocableMethod(label='Email error case for invoice' description='Stamps the contact of the invoice, finds or creates the one follow-up case and links the invoice (Email_Failure_Case__c)')
	public static List<Result> invoiceFailed(List<Request> requests) {
		Set<Id> ids = new Set<Id>();
		for (Request r : requests) {
			ids.add(r.invoiceId);
		}
		Map<Id, Subscription25__Invoice__c> invoices = new Map<Id, Subscription25__Invoice__c>([
			SELECT Id, Name, Subscription25__Invoice_Number__c, Subscription25__Email_Status__c, Subscription25__Email_Error_Message__c,
				Subscription25__Account__c, Subscription25__Contact_Person__c
			FROM Subscription25__Invoice__c WHERE Id IN :ids WITH SYSTEM_MODE]);
		Set<Id> contactIds = new Set<Id>();
		for (Subscription25__Invoice__c i : invoices.values()) {
			if (i.Subscription25__Contact_Person__c != null) {
				contactIds.add(i.Subscription25__Contact_Person__c);
			}
		}
		Map<Id, Contact> contacts = loadContacts(contactIds);
		List<Result> results = new List<Result>();
		Map<Id, Id> caseOfContact = new Map<Id, Id>();
		Map<Id, Id> caseOfAccount = new Map<Id, Id>();
		for (Request r : requests) {
			Result res = new Result();
			res.invoiceId = r.invoiceId;
			results.add(res);
			Subscription25__Invoice__c inv = invoices.get(r.invoiceId);
			if (inv == null || isOwnError(inv.Subscription25__Email_Error_Message__c)) {
				continue;
			}
			String number0 = String.isNotBlank(inv.Subscription25__Invoice_Number__c) ? inv.Subscription25__Invoice_Number__c : inv.Name;
			Contact c = inv.Subscription25__Contact_Person__c == null ? null : contacts.get(inv.Subscription25__Contact_Person__c);
			if (c == null || String.isBlank(c.Email)) {
				// no contact or no address: one open case per account
				if (!caseOfAccount.containsKey(inv.Subscription25__Account__c)) {
					caseOfAccount.put(inv.Subscription25__Account__c, accountCase(inv.Subscription25__Account__c, c, number0));
				}
				res.caseId = caseOfAccount.get(inv.Subscription25__Account__c);
				continue;
			}
			if (!caseOfContact.containsKey(c.Id)) {
				Svc_EmailBounce.Source src = new Svc_EmailBounce.Source();
				src.name = 'Invoice';
				src.reference = number0;
				src.invoiceId = inv.Id;
				Contact upd = Svc_EmailBounce.stamp(c, src);
				if (upd != null) {
					Database.update(new List<Contact>{ upd }, false, RUNNING_MODE);
				}
				caseOfContact.put(c.Id, ensureCase(c.Id, number0, inv.Subscription25__Email_Error_Message__c));
			}
			res.caseId = caseOfContact.get(c.Id);
		}
		// link the invoices to their case (finalized invoices need the Util_System bypass)
		List<Subscription25__Invoice__c> links = new List<Subscription25__Invoice__c>();
		for (Result r : results) {
			if (r.caseId != null) {
				links.add(new Subscription25__Invoice__c(Id = r.invoiceId, Email_Failure_Case__c = r.caseId));
			}
		}
		if (!links.isEmpty()) {
			Boolean curEru = Util_System.getEruIluvatar();
			if (!curEru) {
				Util_System.setEruIluvatar(true);
			}
			Database.update(links, false, RUNNING_MODE);
			if (!curEru) {
				Util_System.setEruIluvatar(false);
			}
		}
		return results;
	}

	public static Boolean isOwnError(String message) {
		if (String.isBlank(message)) {
			return false;
		}
		for (String s : OWN_ERRORS) {
			if (message.containsIgnoreCase(s)) {
				return true;
			}
		}
		return false;
	}

	// the follow-up case of the contact: the open one, a reopened closed one (same address failed again) or a new one. Returns its id.
	public static Id ensureCase(Id contactId, String reference, String detail) {
		Contact c = loadContacts(new Set<Id>{ contactId }).get(contactId);
		if (c == null || String.isBlank(c.Email) || c.Email_Error_Date__c == null) {
			return null;
		}
		if (c.Email_Error_Followup_Case__c != null) {
			List<Case> existing = [SELECT Id, IsClosed, ClosedDate FROM Case WHERE Id = :c.Email_Error_Followup_Case__c WITH SYSTEM_MODE];
			if (!existing.isEmpty()) {
				Case k = existing[0];
				if (!k.IsClosed) {
					return k.Id;
				}
				if (k.ClosedDate >= c.Email_Error_Date__c) {
					// same address failed again after the case was closed
					Database.update(new List<Case>{ new Case(Id = k.Id, Status = 'Reopened') }, false, RUNNING_MODE);
					return k.Id;
				}
			}
		}
		Case n = new Case(
			AccountId = c.AccountId, ContactId = c.Id, Origin = 'Automated', Status = 'New',
			Subject = subject(c),
			Description = 'The email address ' + c.Email + ' of ' + c.Name + ' failed (source: ' + c.Email_Error_Source__c + ', reference: ' + c.Email_Error_Reference__c
				+ ', first failure: ' + c.Email_Error_Date__c.format('yyyy-MM-dd HH:mm') + ').' + (String.isBlank(detail) ? '' : '\n\n' + detail),
			Classification_Type__c = 'Invoicing', Classification_Sub_Type__c = 'Email', Classification_Reason__c = 'Delivery Failure',
			OwnerId = queueId(c.Account.Reseller_Name__c));
		Database.SaveResult sr = Database.insert(n, false, RUNNING_MODE);
		if (!sr.isSuccess()) {
			System.debug(LoggingLevel.ERROR, 'Svc_EmailErrorCase: case not created: ' + sr.getErrors()[0].getMessage());
			return null;
		}
		Database.update(new List<Contact>{ new Contact(Id = c.Id, Email_Error_Followup_Case__c = n.Id) }, false, RUNNING_MODE);
		return n.Id;
	}

	// no usable contact or address: one open case per account
	private static Id accountCase(Id accountId, Contact c, String reference) {
		List<Case> open = [SELECT Id FROM Case WHERE AccountId = :accountId AND IsClosed = false AND Classification_Type__c = 'Invoicing'
			AND Classification_Sub_Type__c = 'Email' AND Classification_Reason__c = 'Missing Email Address' WITH SYSTEM_MODE LIMIT 1];
		if (!open.isEmpty()) {
			return open[0].Id;
		}
		Case n = new Case(AccountId = accountId, ContactId = c == null ? null : c.Id, Origin = 'Automated', Status = 'New',
			Subject = 'Invoice missing email address: ' + reference,
			Description = 'The invoice ' + reference + ' could not be mailed: no billing contact or no email address on the contact. Please investigate.',
			Classification_Type__c = 'Invoicing', Classification_Sub_Type__c = 'Email', Classification_Reason__c = 'Missing Email Address', OwnerId = queueId(accountResellerOf(accountId)));
		Database.SaveResult sr = Database.insert(n, false, RUNNING_MODE);
		return sr.isSuccess() ? n.Id : null;
	}

	// the address was fixed (error cleared): close the open follow-up cases
	public static void closeFor(Set<Id> contactIds) {
		if (contactIds.isEmpty()) {
			return;
		}
		List<Case> toClose = new List<Case>();
		for (Contact c : [SELECT Id, Email_Error_Followup_Case__c FROM Contact WHERE Id IN :contactIds AND Email_Error_Followup_Case__c != null WITH SYSTEM_MODE]) {
			toClose.add(new Case(Id = c.Email_Error_Followup_Case__c, Status = 'Solved'));
		}
		List<Case> open = [SELECT Id FROM Case WHERE Id IN :new Map<Id, Case>(toClose).keySet() AND IsClosed = false WITH SYSTEM_MODE];
		if (!open.isEmpty()) {
			List<Case> upd = new List<Case>();
			for (Case k : open) {
				upd.add(new Case(Id = k.Id, Status = 'Solved'));
			}
			Database.update(upd, false, RUNNING_MODE);
		}
	}

	private static Map<Id, Contact> loadContacts(Set<Id> ids) {
		return new Map<Id, Contact>([SELECT Id, Name, Email, AccountId, Account.Name, Account.Reseller_Name__c, Email_Error_Source__c, Email_Error_Date__c, Email_Error_Address__c, Email_Error_Reference__c,
			Email_Error_Followup_Case__c FROM Contact WHERE Id IN :ids WITH SYSTEM_MODE]);
	}

	private static String accountResellerOf(Id accountId) {
		List<Account> a = [SELECT Reseller_Name__c FROM Account WHERE Id = :accountId WITH SYSTEM_MODE];
		return a.isEmpty() ? null : a[0].Reseller_Name__c;
	}

	// One rule for every case: the queue follows Account.Reseller_Name__c (gqCaseInvoicing<code>). No queue for the code
	// (blank, 2, 3) falls back to NL (1) and is logged, so a wrong queue is not silent.
	private static Map<String, Id> queueCache = new Map<String, Id>();

	private static Id queueId(String reseller) {
		String r = String.isBlank(reseller) || reseller == '2' || reseller == '3' ? '1' : reseller;
		if (r != reseller) {
			System.debug(LoggingLevel.WARN, 'Svc_EmailErrorCase: no invoicing queue for reseller ' + reseller + ', using NL');
		}
		if (!queueCache.containsKey(r)) {
			List<Group> g = [SELECT Id FROM Group WHERE Type = 'Queue' AND DeveloperName = :(QUEUE_BASE + r) WITH SYSTEM_MODE LIMIT 1];
			queueCache.put(r, g.isEmpty() ? UserInfo.getUserId() : g[0].Id);
		}
		return queueCache.get(r);
	}

	// 'Email error <source>: <email> (<account>)', or '(<account> - <contact>)' when the contact name differs from the account name
	@TestVisible private static String subject(Contact c) {
		String who = c.Account.Name;
		if (String.isNotBlank(c.Name) && c.Name != c.Account.Name) {
			who += ' - ' + c.Name;
		}
		return ('Email error ' + c.Email_Error_Source__c + ': ' + c.Email + ' (' + who + ')').abbreviate(255);
	}
}
