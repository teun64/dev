// Email errors from Salesforce sends: when an EmailMessage becomes bounced (IsBounced), the contact that received it gets the error
// source, address and reference: Invoice (RelatedToId = invoice -> invoice number), Service (RelatedToId = case -> case number).
// Marketing Cloud sends create no EmailMessage; those are copied by Batch_MarketingBounceSync (Svc_MarketingBounce).
// The first error of an address stays (source, reference, date); an error on another address replaces it.
// Trigger EmailMessage (before update) only flags the mail (Email_Error_Pending__c); Batch_EmailBounceSync calls process.
public with sharing class Svc_EmailBounce {

	private static final AccessLevel RUNNING_MODE = AccessLevel.SYSTEM_MODE;
	// DML limit guard: each contact is updated on its own (the "rab - Contact" flow faults on multi-row updates with a blank Email_Encrypted__c / Unique_Key__c)
	private static final Integer MAX_CONTACTS = 30;

	public class Source {
		public String name;
		public String reference;
		public Id invoiceId;
		public Id caseId;
	}

	// before update trigger: only marks the bounced mail, no DML; Batch_EmailBounceSync does the work later
	public static void flag(List<EmailMessage> messages, Map<Id, EmailMessage> oldMap) {
		for (EmailMessage m : messages) {
			EmailMessage old = oldMap == null ? null : oldMap.get(m.Id);
			if (m.IsBounced && (old == null || !old.IsBounced) && m.RelatedToId != null && m.Incoming != true) {
				m.Email_Error_Pending__c = true;
			}
		}
	}

	// Stamps the contacts of the flagged mails and sets the flag back to false. Mails without a contact or a known source are also released.
	public static void process(List<EmailMessage> bounced) {
		if (bounced.isEmpty()) {
			return;
		}
		Map<Id, Source> sources = resolveSources(bounced);
		Map<Id, Set<Id>> contactsByMessage = contactsByMessage(bounced);
		Map<Id, Contact> contacts = new Map<Id, Contact>();
		Set<Id> contactIds = new Set<Id>();
		for (Set<Id> s : contactsByMessage.values()) {
			contactIds.addAll(s);
		}
		contacts = new Map<Id, Contact>([SELECT Id, Email, Email_Error_Address__c, Email_Error_Date__c FROM Contact WHERE Id IN :contactIds WITH SYSTEM_MODE]);
		Set<Id> done = new Set<Id>();
		for (EmailMessage m : bounced) {
			Source src = sources.get(m.Id);
			if (src == null || !contactsByMessage.containsKey(m.Id)) {
				continue;
			}
			for (Id cid : contactsByMessage.get(m.Id)) {
				Contact c = contacts.get(cid);
				if (c == null || done.contains(cid) || done.size() >= MAX_CONTACTS) {
					continue;
				}
				done.add(cid);
				Contact upd = stamp(c, src);
				if (upd != null) {
					Database.update(new List<Contact>{ upd }, false, RUNNING_MODE);
				}
				// one follow-up case per contact: new, the open one, or reopened when the same address fails again
				Svc_EmailErrorCase.ensureCase(cid, src.reference, null, null);
			}
		}
		List<EmailMessage> release = new List<EmailMessage>();
		for (EmailMessage m : bounced) {
			release.add(new EmailMessage(Id = m.Id, Email_Error_Pending__c = false));
		}
		Database.update(release, false, RUNNING_MODE);
	}

	// null = nothing to change (no email, or the same address already failed: the first error stays)
	public static Contact stamp(Contact c, Source src) {
		if (String.isBlank(c.Email)) {
			return null;
		}
		if (c.Email_Error_Date__c != null && String.isNotBlank(c.Email_Error_Address__c) && c.Email_Error_Address__c.toLowerCase() == c.Email.toLowerCase()) {
			return null;
		}
		return new Contact(Id = c.Id, Email_Error_Source__c = src.name, Email_Error_Type__c = null, Email_Error_Date__c = Datetime.now(),
			Email_Error_Address__c = c.Email, Email_Error_Reference__c = src.reference, Email_Error_Campaign__c = null,
			Email_Error_Invoice__c = src.invoiceId, Email_Error_Case__c = src.caseId);
	}

	private static Map<Id, Source> resolveSources(List<EmailMessage> bounced) {
		String invoicePrefix = Subscription25__Invoice__c.SObjectType.getDescribe().getKeyPrefix();
		String casePrefix = Case.SObjectType.getDescribe().getKeyPrefix();
		Set<Id> invoiceIds = new Set<Id>();
		Set<Id> caseIds = new Set<Id>();
		for (EmailMessage m : bounced) {
			String p = String.valueOf(m.RelatedToId).substring(0, 3);
			if (p == invoicePrefix) {
				invoiceIds.add(m.RelatedToId);
			} else if (p == casePrefix) {
				caseIds.add(m.RelatedToId);
			}
		}
		Map<Id, Subscription25__Invoice__c> invoices = new Map<Id, Subscription25__Invoice__c>(
			[SELECT Id, Name, Subscription25__Invoice_Number__c FROM Subscription25__Invoice__c WHERE Id IN :invoiceIds WITH SYSTEM_MODE]);
		Map<Id, Case> cases = new Map<Id, Case>([SELECT Id, CaseNumber FROM Case WHERE Id IN :caseIds WITH SYSTEM_MODE]);
		Map<Id, Source> result = new Map<Id, Source>();
		for (EmailMessage m : bounced) {
			Source s = new Source();
			if (invoices.containsKey(m.RelatedToId)) {
				Subscription25__Invoice__c i = invoices.get(m.RelatedToId);
				s.name = 'Invoice';
				s.reference = String.isNotBlank(i.Subscription25__Invoice_Number__c) ? i.Subscription25__Invoice_Number__c : i.Name;
				s.invoiceId = i.Id;
			} else if (cases.containsKey(m.RelatedToId)) {
				s.name = 'Service';
				s.reference = cases.get(m.RelatedToId).CaseNumber;
				s.caseId = m.RelatedToId;
			} else {
				continue;
			}
			result.put(m.Id, s);
		}
		return result;
	}

	// recipients: the contacts linked as To address, otherwise the contacts whose Email equals a ToAddress
	private static Map<Id, Set<Id>> contactsByMessage(List<EmailMessage> bounced) {
		Map<Id, Set<Id>> result = new Map<Id, Set<Id>>();
		for (EmailMessageRelation r : [SELECT EmailMessageId, RelationId FROM EmailMessageRelation
				WHERE EmailMessageId IN :new Map<Id, EmailMessage>(bounced).keySet() AND RelationType = 'ToAddress' WITH SYSTEM_MODE]) {
			if (r.RelationId != null && String.valueOf(r.RelationId).startsWith('003')) {
				add(result, r.EmailMessageId, r.RelationId);
			}
		}
		Map<String, List<Id>> messagesByAddress = new Map<String, List<Id>>();
		for (EmailMessage m : bounced) {
			if (result.containsKey(m.Id) || String.isBlank(m.ToAddress)) {
				continue;
			}
			for (String a : m.ToAddress.split('[;,]')) {
				String key = a.trim().toLowerCase();
				if (String.isNotBlank(key)) {
					if (!messagesByAddress.containsKey(key)) {
						messagesByAddress.put(key, new List<Id>());
					}
					messagesByAddress.get(key).add(m.Id);
				}
			}
		}
		if (!messagesByAddress.isEmpty()) {
			Set<String> addresses = messagesByAddress.keySet();
			for (Contact c : [SELECT Id, Email FROM Contact WHERE Email IN :addresses WITH SYSTEM_MODE LIMIT 200]) {
				for (Id mid : messagesByAddress.get(c.Email.toLowerCase())) {
					add(result, mid, c.Id);
				}
			}
		}
		return result;
	}

	private static void add(Map<Id, Set<Id>> m, Id key, Id value) {
		if (!m.containsKey(key)) {
			m.put(key, new Set<Id>());
		}
		m.get(key).add(value);
	}
}
