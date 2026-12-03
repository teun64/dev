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
	}

	// tests: rows with the keys individualId, bounceType, address, time (Datetime)
	@TestVisible private static List<Map<String, Object>> testRows;

	public static Integer rank(String bounceType) {
		Integer i = TYPES_WORST_FIRST.indexOf(bounceType);
		return i < 0 ? 99 : i;
	}

	public static Map<Id, Bounce> fetchBounces(Datetime since) {
		List<Map<String, Object>> rows = testRows != null ? testRows : queryDataCloud(since);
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
			Bounce old = result.get(contactId);
			if (old == null || rank(b.bounceType) < rank(old.bounceType)
				|| (rank(b.bounceType) == rank(old.bounceType) && b.bounceTime > old.bounceTime)) {
				result.put(contactId, b);
			}
		}
		return result;
	}

	private static List<Map<String, Object>> queryDataCloud(Datetime since) {
		List<Map<String, Object>> rows = new List<Map<String, Object>>();
		String soql = 'SELECT ssot__IndividualId__c, ssot__EmailBounceType__c, ssot__SendtimeEmailAddress__c, ssot__EngagementDateTm__c '
			+ 'FROM ssot__EmailEngagement__dlm WHERE ssot__EmailBounceType__c IN (\'HARD\',\'BLOCK\',\'TECHNICAL\',\'SOFT\') '
			+ 'AND ssot__EngagementDateTm__c >= ' + since.formatGmt('yyyy-MM-dd\'T\'HH:mm:ss.SSS\'Z\'') + ' LIMIT 20000';
		try {
			for (SObject o : Database.query(soql, AccessLevel.SYSTEM_MODE)) {
				rows.add(new Map<String, Object>{
					'individualId' => o.get('ssot__IndividualId__c'),
					'bounceType' => o.get('ssot__EmailBounceType__c'),
					'address' => o.get('ssot__SendtimeEmailAddress__c'),
					'time' => (Datetime) o.get('ssot__EngagementDateTm__c')
				});
			}
		} catch (QueryException e) {
			// no Data Cloud in this org
			System.debug(LoggingLevel.WARN, 'Svc_MarketingBounce: Data Cloud query not available: ' + e.getMessage());
		}
		return rows;
	}

	// What the contact should look like after this bounce; null = nothing to change.
	public static Contact apply(Contact c, Bounce b) {
		// the address was changed after the bounce: nothing to flag
		if (String.isBlank(c.Email) || String.isBlank(b.address) || c.Email.toLowerCase() != b.address.toLowerCase()) {
			return null;
		}
		// same address already flagged: never downgrade (a later SOFT must not hide an earlier HARD)
		if (String.isNotBlank(c.Marketing_Bounce_Address__c) && c.Marketing_Bounce_Address__c.toLowerCase() == b.address.toLowerCase()
			&& rank(c.Marketing_Bounce_Type__c) <= rank(b.bounceType)) {
			return null;
		}
		return new Contact(Id = c.Id, Marketing_Bounce_Type__c = b.bounceType, Marketing_Bounce_Date__c = b.bounceTime, Marketing_Bounce_Address__c = b.address);
	}
}
