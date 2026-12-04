// One "Email error Marketing" follow-up case per contact that is in a "- Fallout" campaign (see Svc_CampaignFallout) and has none yet.
// The case lists the campaigns the contact missed. Reuses Svc_EmailErrorCase.ensureCase (one open case per contact).
// Manual run (test with 10 first):  Database.executeBatch(new Batch_FalloutCases(10), 20);   all:  Database.executeBatch(new Batch_FalloutCases(null), 20);
// Per-contact SOQL/DML in ensureCase, so keep the scope small (<= 20).
global class Batch_FalloutCases implements Database.Batchable<SObject>, Database.Stateful {

	private Integer maxContacts;
	private Integer created = 0;

	global Batch_FalloutCases(Integer maxContacts) {
		this.maxContacts = maxContacts;
	}

	global Database.QueryLocator start(Database.BatchableContext bc) {
		String soql = 'SELECT Id FROM Contact WHERE Email_Error_Source__c = \'Marketing\' AND Email_Error_Followup_Case__c = null AND Email_Error_Date__c != null '
			+ 'AND Id IN (SELECT ContactId FROM CampaignMember WHERE Campaign.Name LIKE \'% - Fallout\') ORDER BY Email_Error_Date__c';
		if (maxContacts != null) {
			soql += ' LIMIT ' + maxContacts;
		}
		return Database.getQueryLocator(soql);
	}

	global void execute(Database.BatchableContext bc, List<Contact> scope) {
		Set<Id> ids = new Map<Id, Contact>(scope).keySet();
		Map<Id, List<String>> missed = new Map<Id, List<String>>();
		for (CampaignMember m : [SELECT ContactId, Campaign.Name FROM CampaignMember WHERE ContactId IN :ids AND Campaign.Name LIKE '% - Fallout' WITH SYSTEM_MODE ORDER BY Campaign.Name]) {
			if (!missed.containsKey(m.ContactId)) {
				missed.put(m.ContactId, new List<String>());
			}
			missed.get(m.ContactId).add(m.Campaign.Name.removeEnd(' - Fallout'));
		}
		for (Id cid : ids) {
			List<String> names = missed.get(cid);
			String detail = names == null ? null : 'The marketing mail could not be delivered. Missed campaigns:\n- ' + String.join(names, '\n- ');
			if (Svc_EmailErrorCase.ensureCase(cid, null, detail, null) != null) {
				created++;
			}
		}
	}

	global void finish(Database.BatchableContext bc) {
		System.debug('Batch_FalloutCases: cases created or reopened: ' + created);
	}
}
