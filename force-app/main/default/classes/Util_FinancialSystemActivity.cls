/**
 * 20261215 TRi Takes over the activities of the financial system (Exact "Activiteiten", entity CommunicationNotes =
 * Gespreksnotitie) into the Salesforce feed of the account.
 *  - read only: GET on activities/CommunicationNotes through Util_FinancialSystem.doRequest (READ credential)
 *  - one LinkPost per note: ParentId = Account (Account.FinancialIdAccount__c), CreatedDate = Created of the note,
 *    CreatedById = User.FinancialIdUser__c of the creator (else the running user; the creator name is always in the body),
 *    Title = TITLE_PREFIX + subject, LinkUrl = link to the note in the financial system (MenuPortal WflRequest, unique per note, used for the duplicate check),
 *    Body = notes + contact (AccountContactRelation.FinancialIdContact__c) + status + creator
 *  - no watermark field: the newest FeedItem with the title prefix gives the start date (minus OVERLAP_HOURS); duplicates are
 *    skipped by LinkUrl (Body and LinkUrl cannot be filtered in SOQL, so the check is made in memory per page)
 *  - dryRun: everything except the insert; the result tells what would be posted
 * Needs "Set Audit Fields upon Record Creation" for the running user (CreatedDate / CreatedById on FeedItem).
 */
public with sharing class Util_FinancialSystemActivity {
	public static final String TITLE_PREFIX = 'Gespreksnotitie: ';
	public static final Integer MAX_PAGES = 40;
	public static final Integer OVERLAP_HOURS = 24;
	public static final Integer BACKFILL_DAYS = 90;
	private static final String ENDPOINT = 'api/v1/{0}/activities/CommunicationNotes';
	@TestVisible private static final String EXECUTION_DATE_LABEL = 'Execution date: ';
	private static final String SELECT_FIELDS = 'ID,Created,Creator,CreatorFullName,Account,AccountName,Contact,ContactFullName,Subject,Notes,Status,StatusDescription,Date';

	public class Result {
		public Integer pages = 0;
		public Integer fetched = 0;
		public Integer posted = 0;
		public Integer duplicates = 0;
		public Integer updated = 0;
		public Integer noAccount = 0;
		public Integer noUser = 0;
		public Integer withContact = 0;
		public Integer noContact = 0;
		public Integer errors = 0;
		public Boolean hasMore = false;
		public Datetime lastCreated;
		public Set<String> unmatchedAccounts = new Set<String>();
		public Set<String> unmatchedUsers = new Set<String>();
		public List<String> saveErrors = new List<String>();

		public override String toString() {
			return 'pages=' + pages + ' fetched=' + fetched + ' posted=' + posted + ' duplicates=' + duplicates + ' updated=' + updated
				+ ' noAccount=' + noAccount + ' noUser=' + noUser + ' withContact=' + withContact + ' noContact=' + noContact
				+ ' errors=' + errors + ' hasMore=' + hasMore + ' lastCreated=' + lastCreated;
		}
	}

	/**
	 * Start date of a normal run: newest imported note minus the overlap, else the backfill window. The lookup is limited to a
	 * recent window (widening): FeedItem is huge and a query by Title only scans it (in prod it ran into REQUEST_RUNNING_TOO_LONG).
	 */
	public static Datetime startDate() {
		return startDate(null);
	}

	/**
	 * Per administration: the posts of all countries share the title prefix, so the newest post of THIS administration is found
	 * by its link (division code in the LinkUrl; LinkUrl cannot be filtered in SOQL, so it is matched in memory).
	 * A country without posts yet starts at the backfill window.
	 */
	public static Datetime startDate(Subscription25__Administration__c admin) {
		String prefix = TITLE_PREFIX + '%';
		String divisionMarker = admin == null ? null : '_Division_=' + admin.Subscription25__Twinfield_Company_Code__c + '&';
		for (Integer days : new List<Integer>{ 3, 14, 60 }) {
			Datetime windowStart = System.now().addDays(-days);
			for (FeedItem f : [
					SELECT CreatedDate, LinkUrl FROM FeedItem WHERE CreatedDate >= :windowStart AND Title LIKE :prefix
					ORDER BY CreatedDate DESC LIMIT 2000]) {
				if (divisionMarker == null || (f.LinkUrl != null && f.LinkUrl.contains(divisionMarker))) {
					return f.CreatedDate.addHours(-OVERLAP_HOURS);
				}
			}
		}
		return System.now().addDays(-BACKFILL_DAYS);
	}

	/**
	 * One administration. since = null: startDate(). onlyAccountGuids: restricts the run to those accounts (tests in acc).
	 * Throws RateLimitException / FinancialSyncException from the callout; the caller logs them.
	 */
	public static Result run(Subscription25__Administration__c admin, Datetime since, Boolean dryRun, Integer maxPages, Set<String> onlyAccountGuids, String logGuid) {
		Result res = new Result();
		Datetime startAt = since == null ? Util_FinancialSystemActivity.startDate(admin) : since;
		String endpoint = String.format(ENDPOINT, new List<String>{ admin.Subscription25__Twinfield_Company_Code__c });
		Map<String, String> params = new Map<String, String>{
			'$select' => SELECT_FIELDS,
			'$filter' => 'Created ge datetime\'' + toExactWallClock(startAt, zone(admin)).formatGmt('yyyy-MM-dd\'T\'HH:mm:ss') + '\'',
			'$orderby' => 'Created asc'
		};

		// all callouts first, DML only after the last one (no callout is allowed after uncommitted work)
		List<Map<String, Object>> allRows = new List<Map<String, Object>>();
		Integer cap = maxPages == null ? MAX_PAGES : maxPages;
		while (res.pages < cap) {
			String body = Util_FinancialSystem.doRequest(admin, Util_FinancialSystem.CredentialPurpose.READ, endpoint, params, 'GET', null, logGuid);
			res.pages++;
			List<Map<String, Object>> rows = new List<Map<String, Object>>();
			String next = null;
			if (String.isNotBlank(body)) {
				Object parsed = JSON.deserializeUntyped(body);
				List<Object> raw;
				if (parsed instanceof List<Object>) {
					raw = (List<Object>) parsed;
				} else {
					Map<String, Object> m = (Map<String, Object>) parsed;
					raw = (List<Object>) m.get('results');
					next = (String) m.get('__next');
				}
				if (raw != null) {
					for (Object o : raw) {
						rows.add((Map<String, Object>) o);
					}
				}
			}
			allRows.addAll(rows);
			if (String.isBlank(next)) {
				break;
			}
			// the next link carries the whole query: split it into endpoint and parameters
			endpoint = 'api/v1/' + next.substringAfter('/api/v1/').substringBefore('?');
			params = new Map<String, String>();
			if (next.contains('?')) {
				for (String kv : next.substringAfter('?').split('&')) {
					List<String> parts = kv.split('=', 2);
					params.put(EncodingUtil.urlDecode(parts[0], 'UTF-8'), parts.size() > 1 ? EncodingUtil.urlDecode(parts[1], 'UTF-8') : '');
				}
			}
			if (res.pages >= cap) {
				res.hasMore = true;
			}
		}
		// in page-sized chunks (oldest first): keeps the IN lists of the lookups small
		for (Integer i = 0; i < allRows.size(); i += 200) {
			Util_FinancialSystemActivity.processPage(admin, slice(allRows, i, 200), dryRun == true, onlyAccountGuids, res);
		}
		return res;
	}

	/**
	 * Test seam: imports the given note rows (same shape as the API rows) without a callout. Sandbox only, so test scenarios
	 * can be played in acc (acc may not read the production division) with synthetic notes on real accounts and users.
	 */
	public static Result importRows(Subscription25__Administration__c admin, List<Map<String, Object>> rows, Boolean dryRun) {
		if (!Util_System.isSandbox() && !Test.isRunningTest()) {
			throw new Util_System.FinancialSyncException('importRows is for sandboxes only.');
		}
		Result res = new Result();
		Util_FinancialSystemActivity.processPage(admin, rows, dryRun == true, null, res);
		return res;
	}

	private static List<Map<String, Object>> slice(List<Map<String, Object>> rows, Integer start, Integer size) {
		List<Map<String, Object>> part = new List<Map<String, Object>>();
		for (Integer i = start; i < Math.min(start + size, rows.size()); i++) {
			part.add(rows[i]);
		}
		return part;
	}

	private static void processPage(Subscription25__Administration__c admin, List<Map<String, Object>> rows, Boolean dryRun, Set<String> onlyAccountGuids, Result res) {
		if (rows.isEmpty()) {
			return;
		}
		Set<String> accountGuids = new Set<String>();
		Set<String> contactGuids = new Set<String>();
		Set<String> userGuids = new Set<String>();
		Datetime minCreated;
		for (Map<String, Object> r : rows) {
			addGuid(accountGuids, r.get('Account'));
			addGuid(contactGuids, r.get('Contact'));
			addGuid(userGuids, r.get('Creator'));
			Datetime created = parseDate(r.get('Created'), zone(admin));
			if (created != null && (minCreated == null || created < minCreated)) {
				minCreated = created;
			}
		}

		Map<String, Id> accountIds = new Map<String, Id>();
		for (Account a : [SELECT Id, FinancialIdAccount__c FROM Account WHERE FinancialIdAccount__c IN :accountGuids WITH SYSTEM_MODE]) {
			accountIds.put(a.FinancialIdAccount__c.toLowerCase(), a.Id);
		}
		Map<String, String> contactNames = new Map<String, String>();
		for (AccountContactRelation acr : [
				SELECT FinancialIdContact__c, Contact.Name FROM AccountContactRelation WHERE FinancialIdContact__c IN :contactGuids WITH SYSTEM_MODE]) {
			contactNames.put(acr.FinancialIdContact__c.toLowerCase(), acr.Contact.Name);
		}
		Map<String, Id> userIds = new Map<String, Id>();
		for (User u : [SELECT Id, FinancialIdUser__c FROM User WHERE FinancialIdUser__c IN :userGuids WITH SYSTEM_MODE]) {
			userIds.put(u.FinancialIdUser__c.toLowerCase(), u.Id);
		}

		// creators without a financial system id on the user: matched on the full name (only when exactly one active user has it)
		Set<String> creatorNames = new Set<String>();
		for (Map<String, Object> r : rows) {
			String g = r.get('Creator') == null ? null : String.valueOf(r.get('Creator')).toLowerCase();
			if (g != null && !userIds.containsKey(g) && r.get('CreatorFullName') != null) {
				creatorNames.add(String.valueOf(r.get('CreatorFullName')).trim());
			}
		}
		Map<String, Id> userIdsByName = new Map<String, Id>();
		Set<String> ambiguousNames = new Set<String>();
		if (!creatorNames.isEmpty()) {
			for (User u : [SELECT Id, Name FROM User WHERE Name IN :creatorNames AND IsActive = true AND UserType = 'Standard' WITH SYSTEM_MODE]) {
				if (userIdsByName.containsKey(u.Name.toLowerCase())) {
					ambiguousNames.add(u.Name.toLowerCase());
				}
				userIdsByName.put(u.Name.toLowerCase(), u.Id);
			}
			for (String n : ambiguousNames) {
				userIdsByName.remove(n);
			}
		}

		// duplicates: links of the notes already in the feed of these accounts since the oldest note of the page
		Map<String, FeedItem> knownPosts = new Map<String, FeedItem>();
		if (!accountIds.isEmpty() && minCreated != null) {
			Datetime floor = minCreated.addMinutes(-1);
			for (FeedItem f : [
					SELECT Id, LinkUrl, Body FROM FeedItem
					WHERE ParentId IN :accountIds.values() AND Title LIKE :(TITLE_PREFIX + '%') AND CreatedDate >= :floor
					WITH SYSTEM_MODE]) {
				knownPosts.put(f.LinkUrl, f);
			}
		}

		List<FeedItem> toInsert = new List<FeedItem>();
		List<FeedItem> toUpdate = new List<FeedItem>();
		for (Map<String, Object> r : rows) {
			res.fetched++;
			String accountGuid = r.get('Account') == null ? null : String.valueOf(r.get('Account')).toLowerCase();
			Datetime created = parseDate(r.get('Created'), zone(admin));
			if (created != null && (res.lastCreated == null || created > res.lastCreated)) {
				res.lastCreated = created;
			}
			if (onlyAccountGuids != null && (accountGuid == null || !onlyAccountGuids.contains(accountGuid))) {
				continue;
			}
			Id accountId = accountGuid == null ? null : accountIds.get(accountGuid);
			if (accountId == null) {
				res.noAccount++;
				if (res.unmatchedAccounts.size() < 20) {
					res.unmatchedAccounts.add(String.valueOf(r.get('AccountName')) + ' ' + accountGuid);
				}
				continue;
			}
			String link = noteLink(admin, String.valueOf(r.get('ID')));
			if (knownPosts.containsKey(link)) {
				res.duplicates++;
				// posts made before the execution date existed get it added to their text (once)
				FeedItem known = knownPosts.get(link);
				String line = executionDateLine(r.get('Date'));
				if (line != null && known != null && known.Body != null && !known.Body.contains(EXECUTION_DATE_LABEL)) {
					known.Body = (known.Body + '\n' + line).left(10000);
					toUpdate.add(known);
				}
				continue;
			}
			String creatorGuid = r.get('Creator') == null ? null : String.valueOf(r.get('Creator')).toLowerCase();
			Id creatorId = creatorGuid == null ? null : userIds.get(creatorGuid);
			if (creatorId == null && r.get('CreatorFullName') != null) {
				creatorId = userIdsByName.get(String.valueOf(r.get('CreatorFullName')).trim().toLowerCase());
			}
			if (creatorId == null) {
				res.noUser++;
				if (res.unmatchedUsers.size() < 20) {
					res.unmatchedUsers.add(String.valueOf(r.get('CreatorFullName')) + ' ' + creatorGuid);
				}
			}
			String contactGuid = r.get('Contact') == null ? null : String.valueOf(r.get('Contact')).toLowerCase();
			String contactName = contactGuid == null ? null : contactNames.get(contactGuid);
			if (contactName != null) res.withContact++; else res.noContact++;

			FeedItem f = new FeedItem(
				ParentId = accountId,
				Type = 'LinkPost',
				Visibility = 'InternalUsers', // internal communication: never visible to external (portal / site) users
				Title = (TITLE_PREFIX + (r.get('Subject') == null ? '' : String.valueOf(r.get('Subject')))).left(255),
				LinkUrl = link,
				Body = buildBody(r, contactName),
				CreatedDate = created,
				CreatedById = creatorId == null ? UserInfo.getUserId() : creatorId
			);
			toInsert.add(f);
			knownPosts.put(link, null);
		}

		if (dryRun) {
			res.updated += toUpdate.size();
			return;
		}
		if (!toUpdate.isEmpty()) {
			for (Database.SaveResult sr : Database.update(toUpdate, false, AccessLevel.SYSTEM_MODE)) {
				if (sr.isSuccess()) {
					res.updated++;
				} else {
					res.errors++;
					addError(res, sr);
				}
			}
		}
		if (toInsert.isEmpty()) {
			return;
		}
		List<Database.SaveResult> saved = Database.insert(toInsert, false, AccessLevel.SYSTEM_MODE);
		List<FeedItem> retry = new List<FeedItem>();
		for (Integer i = 0; i < saved.size(); i++) {
			if (saved[i].isSuccess()) {
				res.posted++;
			} else if (toInsert[i].CreatedById != UserInfo.getUserId()) {
				// e.g. an inactive creator: post as the running user, the creator name stays in the body
				toInsert[i].CreatedById = UserInfo.getUserId();
				retry.add(toInsert[i]);
			} else {
				res.errors++;
				addError(res, saved[i]);
			}
		}
		if (!retry.isEmpty()) {
			List<Database.SaveResult> again = Database.insert(retry, false, AccessLevel.SYSTEM_MODE);
			for (Integer i = 0; i < again.size(); i++) {
				if (again[i].isSuccess()) {
					res.posted++;
				} else {
					res.errors++;
					addError(res, again[i]);
				}
			}
		}
	}

	private static Map<Id, String> adminUrls = new Map<Id, String>();

	/**
	 * Link of the post: opens the note itself in the financial system (docs/MenuPortal -> WflRequest.aspx, the request id is the
	 * note id; double-encoded braces as the web client builds them). Unique per note, so it is also the duplicate key.
	 */
	@TestVisible
	private static String noteLink(Subscription25__Administration__c admin, String noteId) {
		if (!adminUrls.containsKey(admin.Id)) {
			String base = [SELECT Administration_URL__c FROM Subscription25__Administration__c WHERE Id = :admin.Id WITH SYSTEM_MODE].Administration_URL__c;
			String fallback = admin.Reseller__c == '5' ? 'https://start.exactonline.de' : admin.Reseller__c == '6' ? 'https://start.exactonline.co.uk' : 'https://start.exactonline.nl';
			adminUrls.put(admin.Id, String.isBlank(base) ? fallback : base.removeEnd('/'));
		}
		return adminUrls.get(admin.Id) + '/docs/MenuPortal.aspx?_Division_=' + admin.Subscription25__Twinfield_Company_Code__c
			+ '&gopage=WflRequest.aspx%3FID%3D%257b' + noteId.toLowerCase() + '%257d';
	}

	private static void addError(Result res, Database.SaveResult sr) {
		if (res.saveErrors.size() < 10) {
			res.saveErrors.add(sr.getErrors()[0].getStatusCode() + ': ' + sr.getErrors()[0].getMessage());
		}
	}

	@TestVisible
	private static String buildBody(Map<String, Object> r, String contactName) {
		List<String> lines = new List<String>();
		if (r.get('Notes') != null && String.isNotBlank(String.valueOf(r.get('Notes')))) {
			lines.add(String.valueOf(r.get('Notes')));
		}
		lines.add('');
		lines.add('Financial System • Gespreksnotitie');
		if (r.get('CreatorFullName') != null) lines.add('Aangemaakt door: ' + r.get('CreatorFullName'));
		if (contactName != null) lines.add('Contact: ' + contactName);
		else if (r.get('ContactFullName') != null) lines.add('Contact: ' + r.get('ContactFullName'));
		if (r.get('StatusDescription') != null) lines.add('Status: ' + r.get('StatusDescription'));
		String dateLine = executionDateLine(r.get('Date'));
		if (dateLine != null) lines.add(dateLine);
		return String.join(lines, '\n').left(10000);
	}

	private static void addGuid(Set<String> target, Object guid) {
		if (guid != null && String.isNotBlank(String.valueOf(guid))) {
			target.add(String.valueOf(guid).toLowerCase());
		}
	}

	/**
	 * Exact returns (and filters on) Created as Amsterdam wall-clock time written as if it were UTC (verified in prod:
	 * the newest note was 47 minutes "in the future"). These two helpers convert between that and a real Datetime.
	 */
	private static final TimeZone EXACT_TZ = TimeZone.getTimeZone('Europe/Amsterdam');

	@TestVisible
	private static Datetime fromExactWallClock(Datetime wall) {
		return fromExactWallClock(wall, EXACT_TZ);
	}

	@TestVisible
	private static Datetime fromExactWallClock(Datetime wall, TimeZone tz) {
		return Datetime.newInstance(wall.getTime() - tz.getOffset(wall));
	}

	@TestVisible
	private static Datetime toExactWallClock(Datetime real) {
		return toExactWallClock(real, EXACT_TZ);
	}

	@TestVisible
	private static Datetime toExactWallClock(Datetime real, TimeZone tz) {
		return Datetime.newInstance(real.getTime() + tz.getOffset(real));
	}

	// UK: London wall-clock (to be verified against real UK notes in the prod dry run); NL and DE: Amsterdam / Berlin (same offset)
	private static final Map<String, String> ZONE_BY_RESELLER = new Map<String, String>{ '6' => 'Europe/London' };

	@TestVisible
	private static TimeZone zone(Subscription25__Administration__c admin) {
		String id = admin == null ? null : ZONE_BY_RESELLER.get(admin.Reseller__c);
		return id == null ? EXACT_TZ : TimeZone.getTimeZone(id);
	}

	/** "/Date(1767973744583)/" (Amsterdam wall-clock as UTC) to a real Datetime. */
	@TestVisible
	private static Datetime parseDate(Object value) {
		return parseDate(value, EXACT_TZ);
	}

	@TestVisible
	private static Datetime parseDate(Object value, TimeZone tz) {
		if (value == null) {
			return null;
		}
		String s = String.valueOf(value).substringBetween('/Date(', ')/');
		if (String.isBlank(s)) {
			return null;
		}
		return fromExactWallClock(Datetime.newInstance(Long.valueOf(s.substringBefore('+'))), tz);
	}

	/** The "Execution date" of a note: a date without time, sent as "/Date(ms)/" at UTC midnight. No time zone conversion. */
	@TestVisible
	private static Date parseExactDate(Object value) {
		if (value == null) {
			return null;
		}
		String s = String.valueOf(value).substringBetween('/Date(', ')/');
		if (String.isBlank(s)) {
			return null;
		}
		return Datetime.newInstance(Long.valueOf(s.substringBefore('+'))).dateGmt();
	}

	private static String executionDateLine(Object value) {
		Date d = parseExactDate(value);
		return d == null ? null : EXECUTION_DATE_LABEL + Datetime.newInstanceGmt(d, Time.newInstance(0, 0, 0, 0)).formatGmt('dd-MM-yyyy');
	}
}
