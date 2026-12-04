// Marketing bounces: Marketing Cloud Growth sends (Data Cloud) bounce into the Data Cloud DMO ssot__EmailEngagement__dlm only,
// Salesforce does not copy them to the Contact (Contact.IsEmailBounced covers Salesforce sends only). This reads the DMO,
// resolves the contact (the DMO IndividualId is a Contact Id; old converted Lead ids are mapped to their converted Contact)
// and keeps the worst bounce per contact. Used by Batch_MarketingBounceSync.
// The DMO is queried dynamically: orgs without Data Cloud (dev, acc) compile and just return nothing.
public with sharing class Svc_MarketingBounce {

	public static final Integer LOOKBACK_DAYS = 3;
	private static final List<String> TYPES_WORST_FIRST = new List<String>{ 'HARD', 'BLOCK', 'TECHNICAL', 'SOFT' };

	public class Bounce {
		public Id contactId;
		public String bounceType;
		public Datetime bounceTime;
		public String address;
		public Id campaignId;
		public String reference;
		// every bounce of this contact in the period (one per row), the other fields are the worst one
		public List<Bounce> all = new List<Bounce>();

		// copy without the list (no circular reference, so a Stateful batch can serialize it)
		public Bounce copy() {
			Bounce c = new Bounce();
			c.contactId = contactId;
			c.bounceType = bounceType;
			c.bounceTime = bounceTime;
			c.address = address;
			c.campaignId = campaignId;
			c.reference = reference;
			return c;
		}
	}

	// tests: rows with the keys individualId, bounceType, address, time (Datetime), optional campaignId, reference
	@TestVisible private static List<Map<String, Object>> testRows;
	// tests: BulkEmailMessage rows with the keys id, campaignId, name
	@TestVisible private static List<Map<String, String>> testMessages;

	public static Integer rank(String bounceType) {
		Integer i = TYPES_WORST_FIRST.indexOf(bounceType);
		return i < 0 ? 99 : i;
	}

	public static Map<Id, Bounce> fetchBounces(Datetime since) {
		List<Map<String, Object>> rows = testRows != null ? testRows : queryDataCloud(since);
		addCampaigns(rows);
		Set<Id> leadIds = new Set<Id>();
		for (Map<String, Object> r : rows) {
			String ind = (String) r.get('individualId');
			if (String.isNotBlank(ind) && ind.startsWith('00Q')) {
				leadIds.add((Id) ind);
			}
		}
		Map<Id, Id> leadToContact = new Map<Id, Id>();
		if (!leadIds.isEmpty()) {
			for (Lead l : [SELECT Id, ConvertedContactId FROM Lead WHERE Id IN :leadIds AND IsConverted = true AND ConvertedContactId != null WITH SYSTEM_MODE]) {
				leadToContact.put(l.Id, l.ConvertedContactId);
			}
		}
		Map<Id, Bounce> result = new Map<Id, Bounce>();
		Map<Id, List<Bounce>> allOf = new Map<Id, List<Bounce>>();
		for (Map<String, Object> r : rows) {
			String ind = (String) r.get('individualId');
			if (String.isBlank(ind)) {
				continue;
			}
			Id contactId = ind.startsWith('003') ? (Id) ind : leadToContact.get((Id) ind);
			String type = (String) r.get('bounceType');
			if (contactId == null || rank(type) == 99) {
				continue;
			}
			Bounce b = new Bounce();
			b.contactId = contactId;
			b.bounceType = type;
			b.bounceTime = (Datetime) r.get('time');
			b.address = (String) r.get('address');
			b.campaignId = (Id) r.get('campaignId');
			b.reference = (String) r.get('reference');
			if (!allOf.containsKey(contactId)) {
				allOf.put(contactId, new List<Bounce>());
			}
			allOf.get(contactId).add(b.copy());
			Bounce old = result.get(contactId);
			if (old == null || rank(b.bounceType) < rank(old.bounceType)
				|| (rank(b.bounceType) == rank(old.bounceType) && b.bounceTime > old.bounceTime)) {
				result.put(contactId, b);
			}
		}
		for (Id cid : result.keySet()) {
			result.get(cid).all = allOf.get(cid);
		}
		return result;
	}

	private static List<Map<String, Object>> queryDataCloud(Datetime since) {
		List<Map<String, Object>> rows = new List<Map<String, Object>>();
		String soql = 'SELECT ssot__IndividualId__c, ssot__BulkEmailMessageId__c, ssot__EmailBounceType__c, ssot__SendtimeEmailAddress__c, ssot__EngagementDateTm__c '
			+ 'FROM ssot__EmailEngagement__dlm WHERE ssot__EmailBounceType__c IN (\'HARD\',\'BLOCK\',\'TECHNICAL\',\'SOFT\') '
			+ 'AND ssot__EngagementDateTm__c >= ' + since.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss.SSS\'Z\'') + ' LIMIT 20000';
		try {
			for (SObject o : Database.query(soql, AccessLevel.SYSTEM_MODE)) {
				rows.add(new Map<String, Object>{
					'individualId' => o.get('ssot__IndividualId__c'),
					'bounceType' => o.get('ssot__EmailBounceType__c'),
					'address' => o.get('ssot__SendtimeEmailAddress__c'),
					'time' => (Datetime) o.get('ssot__EngagementDateTm__c'),
					'messageId' => o.get('ssot__BulkEmailMessageId__c')
				});
			}
		} catch (QueryException e) {
			// no Data Cloud in this org
			System.debug(LoggingLevel.WARN, 'Svc_MarketingBounce: Data Cloud query not available: ' + e.getMessage());
		}
		return rows;
	}

	// Resolves the campaign of each bounced mail: engagement -> BulkEmailMessage (CampaignId, Name) -> Campaign name.
	// The campaign is optional: when a step is not possible the row keeps the message name or nothing.
	private static void addCampaigns(List<Map<String, Object>> rows) {
		Set<String> messageIds = new Set<String>();
		for (Map<String, Object> r : rows) {
			if (r.get('messageId') != null) {
				messageIds.add((String) r.get('messageId'));
			}
		}
		if (messageIds.isEmpty()) {
			return;
		}
		Map<String, String> campaignOf = new Map<String, String>();
		Map<String, String> nameOf = new Map<String, String>();
		if (testMessages != null) {
			for (Map<String, String> m : testMessages) {
				campaignOf.put(m.get('id'), m.get('campaignId'));
				nameOf.put(m.get('id'), m.get('name'));
			}
		} else {
			try {
				for (SObject m : Database.queryWithBinds('SELECT ssot__Id__c, ssot__CampaignId__c, ssot__Name__c FROM ssot__BulkEmailMessage__dlm WHERE ssot__Id__c IN :ids',
						new Map<String, Object>{ 'ids' => messageIds }, AccessLevel.SYSTEM_MODE)) {
					campaignOf.put((String) m.get('ssot__Id__c'), (String) m.get('ssot__CampaignId__c'));
					nameOf.put((String) m.get('ssot__Id__c'), (String) m.get('ssot__Name__c'));
				}
			} catch (QueryException e) {
				System.debug(LoggingLevel.WARN, 'Svc_MarketingBounce: BulkEmailMessage not available: ' + e.getMessage());
				return;
			}
		}
		Set<Id> campaignIds = new Set<Id>();
		for (String c : campaignOf.values()) {
			if (String.isNotBlank(c) && c.startsWith('701')) {
				campaignIds.add((Id) c);
			}
		}
		Map<Id, Campaign> campaigns = new Map<Id, Campaign>([SELECT Id, Name FROM Campaign WHERE Id IN :campaignIds WITH SYSTEM_MODE]);
		for (Map<String, Object> r : rows) {
			String mid = (String) r.get('messageId');
			String c = campaignOf.get(mid);
			if (String.isNotBlank(c) && c.startsWith('701') && campaigns.containsKey((Id) c)) {
				r.put('campaignId', (Id) c);
				r.put('reference', campaigns.get((Id) c).Name);
			} else {
				r.put('reference', nameOf.get(mid));
			}
		}
	}

	// What the contact should look like after this bounce; null = nothing to change.
	public static Contact apply(Contact c, Bounce b) {
		// the address was changed after the bounce: nothing to flag
		if (String.isBlank(c.Email) || String.isBlank(b.address) || c.Email.toLowerCase() != b.address.toLowerCase()) {
			return null;
		}
		Boolean sameAddress = String.isNotBlank(c.Email_Error_Address__c) && c.Email_Error_Address__c.toLowerCase() == b.address.toLowerCase();
		// same address already flagged by another source (Invoice, Service): the first source and reference stay, only the type is added
		if (sameAddress && c.Email_Error_Source__c != 'Marketing') {
			return String.isBlank(c.Email_Error_Type__c) ? new Contact(Id = c.Id, Email_Error_Type__c = b.bounceType) : null;
		}
		// same address already flagged by marketing: never downgrade (a later SOFT must not hide an earlier HARD)
		if (sameAddress && rank(c.Email_Error_Type__c) <= rank(b.bounceType)) {
			return null;
		}
		return new Contact(Id = c.Id, Email_Error_Source__c = 'Marketing', Email_Error_Type__c = b.bounceType, Email_Error_Date__c = b.bounceTime,
			Email_Error_Address__c = b.address, Email_Error_Reference__c = b.reference, Email_Error_Campaign__c = b.campaignId,
			Email_Error_Invoice__c = null, Email_Error_Case__c = null);
	}
}
