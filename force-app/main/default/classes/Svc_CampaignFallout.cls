// Fallout campaigns: a main campaign with Collect_Fallout__c on gets a "- Fallout" twin with the same structure.
// Bounced members of the main campaign or of one of its child campaigns are added to the twin of that campaign.
//   main (Collect_Fallout__c)          -> "<main> - Fallout"            (created once, linked in Fallout_Campaign__c)
//   child campaign (ParentId = main)   -> "<child> - Fallout" under the Fallout main
// A campaign without parent is its own main. Names can be changed afterwards, the link is Fallout_Campaign__c.
// Used by Batch_MarketingBounceSync (every bounce of a contact whose current address is the bounced address).
public with sharing class Svc_CampaignFallout {

	private static final AccessLevel RUNNING_MODE = AccessLevel.SYSTEM_MODE;
	public static final String SUFFIX = ' - Fallout';

	// returns the number of contacts added to a Fallout campaign
	public static Integer collect(List<Svc_MarketingBounce.Bounce> bounces) {
		Set<Id> ids = new Set<Id>();
		Set<String> names = new Set<String>();
		for (Svc_MarketingBounce.Bounce b : bounces) {
			if (b.campaignId != null) {
				ids.add(b.campaignId);
			} else if (String.isNotBlank(b.reference)) {
				names.add(b.reference);
			}
		}
		if (ids.isEmpty() && names.isEmpty()) {
			return 0;
		}
		Map<Id, Campaign> byId = new Map<Id, Campaign>();
		Map<String, Campaign> byName = new Map<String, Campaign>();
		for (Campaign c : [SELECT Id, Name, Type, Status, ParentId, Collect_Fallout__c, Fallout_Campaign__c,
				Parent.Name, Parent.Collect_Fallout__c, Parent.Fallout_Campaign__c, Parent.Type
				FROM Campaign WHERE Id IN :ids OR Name IN :names WITH SYSTEM_MODE]) {
			byId.put(c.Id, c);
			byName.put(c.Name, c);
		}
		// fallout campaign per original campaign (created when needed), contacts per original campaign
		Map<Id, Set<Id>> contactsPerCampaign = new Map<Id, Set<Id>>();
		for (Svc_MarketingBounce.Bounce b : bounces) {
			Campaign c = b.campaignId != null ? byId.get(b.campaignId) : byName.get(b.reference);
			if (c == null || !isCollecting(c)) {
				continue;
			}
			if (!contactsPerCampaign.containsKey(c.Id)) {
				contactsPerCampaign.put(c.Id, new Set<Id>());
			}
			contactsPerCampaign.get(c.Id).add(b.contactId);
		}
		if (contactsPerCampaign.isEmpty()) {
			return 0;
		}
		Map<Id, Id> mainFallout = new Map<Id, Id>();
		Map<Id, Id> falloutOf = new Map<Id, Id>();
		for (Id cid : contactsPerCampaign.keySet()) {
			falloutOf.put(cid, ensureFallout(byId.get(cid), mainFallout));
		}
		Set<Id> falloutIds = new Set<Id>(falloutOf.values());
		Set<Id> allContacts = new Set<Id>();
		for (Set<Id> s : contactsPerCampaign.values()) {
			allContacts.addAll(s);
		}
		Set<String> existing = new Set<String>();
		for (CampaignMember m : [SELECT CampaignId, ContactId FROM CampaignMember WHERE CampaignId IN :falloutIds AND ContactId IN :allContacts WITH SYSTEM_MODE]) {
			existing.add(m.CampaignId + '|' + m.ContactId);
		}
		List<CampaignMember> add = new List<CampaignMember>();
		for (Id cid : contactsPerCampaign.keySet()) {
			Id fid = falloutOf.get(cid);
			for (Id contactId : contactsPerCampaign.get(cid)) {
				if (existing.add(fid + '|' + contactId)) {
					add.add(new CampaignMember(CampaignId = fid, ContactId = contactId));
				}
			}
		}
		Integer added = 0;
		for (Database.SaveResult sr : Database.insert(add, false, RUNNING_MODE)) {
			if (sr.isSuccess()) {
				added++;
			} else {
				System.debug(LoggingLevel.WARN, 'Svc_CampaignFallout: ' + sr.getErrors()[0].getMessage());
			}
		}
		return added;
	}

	public static final String FALLBACK_SUFFIX = ' - Fallback';

	// Fallback campaigns ("<name> - Fallback"): the mail went to the invoice contact because the Main contact bounced. A bounce here means the
	// original contact is still unreachable: its follow-up case (or a new one) gets a comment. The original contact is already in the Fallout campaign.
	// Members carry the original contact in Original_Contact__c. Idempotent (the nightly lookback sees a bounce several times). Max 25 per call.
	public static Integer fallbackFailed(List<Svc_MarketingBounce.Bounce> bounces) {
		Set<Id> ids = new Set<Id>();
		Set<String> names = new Set<String>();
		for (Svc_MarketingBounce.Bounce b : bounces) {
			if (b.campaignId != null) {
				ids.add(b.campaignId);
			} else if (String.isNotBlank(b.reference)) {
				names.add(b.reference);
			}
		}
		if (ids.isEmpty() && names.isEmpty()) {
			return 0;
		}
		Set<Id> fallbackIds = new Set<Id>();
		Map<String, Id> fallbackByName = new Map<String, Id>();
		for (Campaign c : [SELECT Id, Name FROM Campaign WHERE (Id IN :ids OR Name IN :names) AND Name LIKE '% - Fallback' WITH SYSTEM_MODE]) {
			fallbackIds.add(c.Id);
			fallbackByName.put(c.Name, c.Id);
		}
		if (fallbackIds.isEmpty()) {
			return 0;
		}
		Map<String, Svc_MarketingBounce.Bounce> bounceOf = new Map<String, Svc_MarketingBounce.Bounce>();
		Set<Id> contactIds = new Set<Id>();
		for (Svc_MarketingBounce.Bounce b : bounces) {
			Id cid = b.campaignId != null ? b.campaignId : fallbackByName.get(b.reference);
			if (cid != null && fallbackIds.contains(cid)) {
				bounceOf.put(cid + '|' + b.contactId, b);
				contactIds.add(b.contactId);
			}
		}
		Integer done = 0;
		for (CampaignMember m : [SELECT CampaignId, ContactId, Contact.Name, Contact.Email, Original_Contact__c FROM CampaignMember
				WHERE CampaignId IN :fallbackIds AND ContactId IN :contactIds AND Original_Contact__c != null WITH SYSTEM_MODE LIMIT 25]) {
			Svc_MarketingBounce.Bounce b = bounceOf.get(m.CampaignId + '|' + m.ContactId);
			if (b == null) {
				continue;
			}
			String note = 'The Fallback mail to ' + m.Contact.Email + ' (' + m.Contact.Name + ', invoice contact) also bounced (' + b.bounceType + '). The customer is still not reached.';
			Id caseId = Svc_EmailErrorCase.ensureCase(m.Original_Contact__c, null, note, null);
			if (caseId == null) {
				continue;
			}
			String key = 'The Fallback mail to ' + m.Contact.Email + ' %';
			if ([SELECT COUNT() FROM CaseComment WHERE ParentId = :caseId AND CommentBody LIKE :key WITH SYSTEM_MODE] == 0) {
				Database.insert(new CaseComment(ParentId = caseId, CommentBody = note), false, RUNNING_MODE);
				done++;
			}
		}
		return done;
	}

	// the switch sits on the main campaign: the parent, or the campaign itself when it has no parent
	@TestVisible private static Boolean isCollecting(Campaign c) {
		return c.ParentId != null ? c.Parent.Collect_Fallout__c == true : c.Collect_Fallout__c == true;
	}

	// finds or creates the Fallout twin of a campaign (and of its main, once per main)
	private static Id ensureFallout(Campaign c, Map<Id, Id> mainFallout) {
		if (c.ParentId == null) {
			return twin(c, null);
		}
		if (!mainFallout.containsKey(c.ParentId)) {
			Id f = c.Parent.Fallout_Campaign__c;
			if (f == null) {
				f = twin(new Campaign(Id = c.ParentId, Name = c.Parent.Name, Type = c.Parent.Type), null);
			}
			mainFallout.put(c.ParentId, f);
		}
		return twin(c, mainFallout.get(c.ParentId));
	}

	private static Id twin(Campaign c, Id parentId) {
		if (c.Fallout_Campaign__c != null) {
			return c.Fallout_Campaign__c;
		}
		Campaign f = new Campaign(Name = (c.Name + SUFFIX).abbreviate(80), Type = c.Type, Status = 'In Progress', IsActive = true, ParentId = parentId);
		insert f;
		update new Campaign(Id = c.Id, Fallout_Campaign__c = f.Id);
		c.Fallout_Campaign__c = f.Id;
		return f.Id;
	}
}
