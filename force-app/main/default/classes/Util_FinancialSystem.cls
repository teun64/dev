/**
 * Generic financial system (Exact Online) layer, shared by Util_FinancialSystemAccount,
 * Util_FinancialSystem_Order and Util_FinancialSystem_Invoice.
 *
 * - Every call goes through the administration's Named Credential (Util_OAuth: transport + OAuth_Log__c).
 * - Sandbox guard: a call is refused unless Util_System.isFinancialSyncAllowed(admin), and a sandbox never
 *   calls a production division (FinancialSystemProductionDivision__mdt), checked on the administration and the URL.
 * - Rate limits: Exact returns X-RateLimit-* headers on every response (minutely + daily, per app and
 *   division). Batch_FinancialSystemRateLimitCheck reads them daily into the administration; every
 *   response updates them in memory and saveLimits() stores them after the callouts. Batches ask
 *   hasBatchCapacity(n) before a unit of work: minutely reserve + at most FinancialRateLimitMaxPercentage__c
 *   of the daily limit. A 429 marks the administration as limited.
 * - Errors are never swallowed: an Exact error, a non-2xx status or a callout exception becomes a
 *   Util_System.FinancialSyncException (isRateLimited tells a 429 apart).
 */
public without sharing class Util_FinancialSystem {
	public static final String SYNC_EXACT = 'Exact';

	// calls kept free per minute for manual "sync now" actions; daily: see FinancialRateLimitMaxPercentage__c
	public static final Integer MINUTELY_RESERVE = 5;
	// daily reserve used only when the daily limit itself is unknown
	public static final Integer DAILY_RESERVE = 250;
	// an administration whose Exact returns no X-RateLimit headers (Exact DE, 2026-10-15) is treated like the smallest
	// known one (UK: 10,000 a day, user decision); its calls are then counted by the sync itself until midnight UTC
	public static final Integer ASSUMED_DAILY_LIMIT = 10000;

	private static final Set<String> RESPONSE_FIELDS_TO_STRIP = new Set<String>{
		'SalesOrderLines', 'Approved', 'Created', 'DeliveryDate', 'Modified', 'OrderDate', 'BankAccounts'
	};

	public class RateLimitException extends Exception {}

	/**
	 * Which credential (and which rate-limit state) a call belongs to. SYNC: the custom Apex sync (account, contact, order)
	 * and the other callers, on the administration's credential. FINALIZE: Batch_FinancialSystemFinalizeInvoices, on its own
	 * credential stored on the Business Entity (own Exact app = own API limit).
	 */
	public enum CredentialPurpose { SYNC, FINALIZE, READ }

	@TestVisible
	private static Map<String, Business_Entities__c> entitiesByReseller;

	/** The Business Entity of a reseller (joined by value, see Business_Entities__c.Reseller__c), or null. */
	public static Business_Entities__c getEntity(String reseller) {
		if (Util_FinancialSystem.entitiesByReseller == null) {
			Util_FinancialSystem.entitiesByReseller = new Map<String, Business_Entities__c>();
			for (Business_Entities__c e : [
					SELECT Id, Reseller__c, FinSys_TM__c, FinSys_FI__c, FinSys_RO__c, FinSysAccountManagerDefault__c,
						FinalizeDailyLimit__c, FinalizeRateLimitMaxPercentage__c, FinalizeRateLimitRemaining__c, FinalizeRateLimitResetOn__c,
						SyncDailyLimit__c, SyncRateLimitMaxPercentage__c, SyncRateLimitRemaining__c, SyncRateLimitResetOn__c
					FROM Business_Entities__c WITH SYSTEM_MODE]) {
				Util_FinancialSystem.entitiesByReseller.put(e.Reseller__c, e);
			}
		}
		return String.isBlank(reseller) ? null : Util_FinancialSystem.entitiesByReseller.get(reseller);
	}

	/**
	 * The Named Credential for a purpose. SYNC: Business_Entities__c.FinSys_TM__c, else the administration's own credential. FINALIZE (FinSys_FI__c) has no fallback: without its own credential the administration is skipped,
	 * so the finalize batch never uses (and eats the limit of) the shared credential.
	 */
	public static String namedCredential(Subscription25__Administration__c admin, CredentialPurpose purpose) {
		if (admin == null) {
			return null;
		}
		if (purpose == CredentialPurpose.FINALIZE) {
			String nc = Util_FinancialSystem.getEntity(admin.Reseller__c)?.FinSys_FI__c;
			return String.isBlank(nc) ? null : nc.trim();
		}
		// READ: the Business Entity's own read-only credential (FinSys_RO__c) when filled, else the SYNC credential below (shared Exact app and limit)
		if (purpose == CredentialPurpose.READ) {
			String ro = Util_FinancialSystem.getEntity(admin.Reseller__c)?.FinSys_RO__c;
			if (String.isNotBlank(ro)) {
				return ro.trim();
			}
		}
		// SYNC: the Business Entity's own credential (FinSys_TM__c), else the administration's
		String tm = Util_FinancialSystem.getEntity(admin.Reseller__c)?.FinSys_TM__c;
		return String.isBlank(tm) ? admin.Subscription25__Named_Credential__c : tm.trim();
	}

	// ---------------------------------------------------------------- administration

	/**
	 * The administration for a reseller (Account.Reseller_Name__c), or null when there is none.
	 */
	public static Subscription25__Administration__c getAdministrationForReseller(String reseller) {
		if (String.isBlank(reseller)) {
			return null;
		}
		return Util_System.getAdministration(Util_System.getAdminExternalId(Long.valueOf(reseller)));
	}

	/**
	 * True when the administration syncs to Exact, is active and may be called from this org.
	 */
	public static Boolean isSyncEnabled(Subscription25__Administration__c admin) {
		return Util_FinancialSystem.isSyncEnabled(admin, CredentialPurpose.SYNC);
	}

	/** Same, for the credential of the given purpose (FINALIZE: the Business Entity's own credential must be filled). */
	public static Boolean isSyncEnabled(Subscription25__Administration__c admin, CredentialPurpose purpose) {
		return admin != null
			&& admin.Subscription25__Active__c
			&& admin.Subscription25__Synchronisation__c == Util_FinancialSystem.SYNC_EXACT
			&& String.isNotBlank(Util_FinancialSystem.namedCredential(admin, purpose))
			&& Util_System.isFinancialSyncAllowed(admin)
			&& !(Util_FinancialSystem.isSandbox() && admin.Subscription25__Twinfield_Company_Code__c != null
				&& Util_FinancialSystem.getProductionDivisions().contains(admin.Subscription25__Twinfield_Company_Code__c.trim()));
	}

	// ---------------------------------------------------------------- trigger hooks

	@TestVisible
	private static Boolean triggerHooksOverride;

	/**
	 * True when the record trigger hooks (OrderFinancialSystem, ContactFinancialSystem, AccountContactRelation)
	 * may act: only once the account sync step (JobDispatcherStep Minut_FinancialSystemAccountSync) is active,
	 * so the rebuild can be deployed to an org without changing its current behaviour. Always on in tests.
	 */
	public static Boolean areTriggerHooksEnabled() {
		if (Util_FinancialSystem.triggerHooksOverride != null) {
			return Util_FinancialSystem.triggerHooksOverride;
		}
		JobDispatcherStep__mdt step = JobDispatcherStep__mdt.getInstance('Minut_FinancialSystemAccountSync');
		return Test.isRunningTest() || (step != null && step.IsActive__c == true);
	}

	// ---------------------------------------------------------------- requests

	/** HTTP status of the last failed request (null: no response); Svc_FinancialSystemSyncAlert.categorize reads it */
	public static Integer lastErrorStatus;

	/**
	 * Calls the financial system and returns the serialized "d" payload ('' for 204 No Content).
	 * Throws Util_System.FinancialSyncException on any failure; RateLimitException on 429 / no capacity.
	 */
	public static String doRequest(Subscription25__Administration__c admin, String endpoint, Map<String, String> params,
			String method, String requestBody, String logGuid) {
		return Util_FinancialSystem.doRequest(admin, CredentialPurpose.SYNC, endpoint, params, method, requestBody, logGuid);
	}

	public static String doRequest(Subscription25__Administration__c admin, CredentialPurpose purpose, String endpoint, Map<String, String> params,
			String method, String requestBody, String logGuid) {
		Util_FinancialSystem.lastErrorStatus = null;
		String namedCredential = Util_FinancialSystem.namedCredential(admin, purpose);
		if (admin != null && String.isBlank(namedCredential)) {
			throw new Util_System.FinancialSyncException('No ' + purpose.name() + ' Named Credential configured for ' + admin.Name + '.');
		}
		if (admin == null || !Util_System.isFinancialSyncAllowed(admin)) {
			throw new Util_System.FinancialSyncException('Financial system sync is not allowed for this administration from this org.');
		}
		Util_FinancialSystem.assertNotProductionFromSandbox(admin, endpoint);
		Util_FinancialSystem.Limits lim = Util_FinancialSystem.getLimits(admin, purpose);
		if (!lim.hasCapacity(1)) {
			throw new Util_FinancialSystem.RateLimitException('Financial system rate limit reached for ' + admin.Name + '; retry after the reset.');
		}

		HttpResponse res;
		try {
			res = Util_OAuth.getInstance(namedCredential, logGuid).doRequest(endpoint, params, method, requestBody);
		} catch (CalloutException e) {
			throw new Util_System.FinancialSyncException('Callout to the financial system failed: ' + e.getMessage());
		}
		lim.register(res);

		Integer status = res.getStatusCode();
		if (status < 200 || status > 299) {
			Util_FinancialSystem.lastErrorStatus = status;
		}
		if (status == 204) {
			return '';
		}
		if (status == 429) {
			throw new Util_FinancialSystem.RateLimitException('Financial system rate limit reached (429) for ' + admin.Name + '.');
		}
		// Exact answers 500 when a bank account already exists; callers handle this marker
		if (status == 500 && endpoint.contains('BankAccounts')) {
			return '500';
		}

		String body = res.getBody();
		Object parsed;
		try {
			parsed = String.isBlank(body) ? null : JSON.deserializeUntyped(body);
		} catch (JSONException e) {
			throw new Util_System.FinancialSyncException('Unreadable response from the financial system (HTTP ' + status + '): ' + body?.left(255));
		}
		if (parsed instanceof Map<String, Object>) {
			Map<String, Object> dirty = (Map<String, Object>) parsed;
			if (dirty.containsKey('error')) {
				throw new Util_System.FinancialSyncException(Util_FinancialSystem.getErrorMessage(dirty));
			}
			if (status < 200 || status > 299) {
				throw new Util_System.FinancialSyncException('Financial system returned HTTP ' + status + ': ' + body.left(255));
			}
			Object d = dirty.get('d');
			if (d instanceof Map<String, Object>) {
				// some fields break deserialization into the request wrappers
				for (String field : Util_FinancialSystem.RESPONSE_FIELDS_TO_STRIP) {
					((Map<String, Object>) d).remove(field);
				}
			}
			return JSON.serialize(d);
		}
		if (status < 200 || status > 299) {
			throw new Util_System.FinancialSyncException('Financial system returned HTTP ' + status + ': ' + body?.left(255));
		}
		return parsed == null ? '' : JSON.serialize(parsed);
	}

	// ---------------------------------------------------------------- sandbox backstop

	@TestVisible
	private static Boolean sandboxOverride;
	private static Set<String> productionDivisions;

	private static Boolean isSandbox() {
		return Util_FinancialSystem.sandboxOverride != null ? Util_FinancialSystem.sandboxOverride : Util_System.isSandbox();
	}

	/**
	 * Production divisions of the financial system (FinancialSystemProductionDivision__mdt).
	 */
	public static Set<String> getProductionDivisions() {
		if (Util_FinancialSystem.productionDivisions == null) {
			Util_FinancialSystem.productionDivisions = new Set<String>();
			for (FinancialSystemProductionDivision__mdt d : FinancialSystemProductionDivision__mdt.getAll().values()) {
				if (String.isNotBlank(d.Division__c)) {
					Util_FinancialSystem.productionDivisions.add(d.Division__c.trim());
				}
			}
		}
		return Util_FinancialSystem.productionDivisions;
	}

	/**
	 * Backstop: a sandbox never calls a production division, whatever the Administration says (the Exact login
	 * used in sandboxes can also reach production). Checks the administration's division and the URL.
	 */
	@TestVisible
	private static void assertNotProductionFromSandbox(Subscription25__Administration__c admin, String endpoint) {
		if (!Util_FinancialSystem.isSandbox()) {
			return;
		}
		Set<String> prod = Util_FinancialSystem.getProductionDivisions();
		String division = admin.Subscription25__Twinfield_Company_Code__c == null ? null : admin.Subscription25__Twinfield_Company_Code__c.trim();
		String urlDivision;
		Matcher m = Pattern.compile('api/v1/(\\d+)/').matcher(endpoint == null ? '' : endpoint);
		if (m.find()) {
			urlDivision = m.group(1);
		}
		if ((division != null && prod.contains(division)) || (urlDivision != null && prod.contains(urlDivision))) {
			throw new Util_System.FinancialSyncException('Blocked: this sandbox may not call production division '
				+ (urlDivision != null && prod.contains(urlDivision) ? urlDivision : division) + ' of the financial system (administration ' + admin.Name + ').');
		}
	}

	private static String getErrorMessage(Map<String, Object> dirty) {
		try {
			Map<String, Object> errMap = (Map<String, Object>) dirty.get('error');
			Object msg = errMap.get('message');
			if (msg instanceof Map<String, Object>) {
				return (String) ((Map<String, Object>) msg).get('value');
			}
			return String.valueOf(msg);
		} catch (Exception e) {
			return JSON.serialize(dirty.get('error')).left(255);
		}
	}

	/**
	 * Escapes and normalises a value for an OData string literal in a $filter (same rules as Util_Exact).
	 */
	public static String odataString(String str) {
		if (String.isBlank(str)) {
			return str;
		}
		String retStr = str.replaceAll('\'', '\'\'');
		retStr = retStr.replaceAll('[\\s]', ' ');
		retStr = retStr.replaceAll('[*|\\t]', '');
		retStr = retStr.replace('  ', ' ');
		retStr = retStr.trim();
		return EncodingUtil.urlEncode(retStr, 'UTF-8');
	}

	// ---------------------------------------------------------------- retry back-off

	// 15 min, 30 min, 1 h, ... capped at 24 h; parked for a week after MAX_ATTEMPTS failed attempts
	public static final Integer MAX_ATTEMPTS = 8;
	private static final Integer BACKOFF_BASE_MINUTES = 15;
	private static final Integer BACKOFF_MAX_MINUTES = 24 * 60;

	/**
	 * When a record that failed its sync for the given number of times in a row may be tried again.
	 */
	public static Datetime nextAttempt(Integer attempts) {
		if (attempts >= MAX_ATTEMPTS) {
			return System.now().addDays(7);
		}
		Integer minutes = Math.min(BACKOFF_MAX_MINUTES, BACKOFF_BASE_MINUTES * (Integer) Math.pow(2, Math.max(attempts, 1) - 1));
		return System.now().addMinutes(minutes);
	}

	// ---------------------------------------------------------------- relation settings

	private static Map<Id, Map<String, Map<String, String>>> relationIds;

	/**
	 * Exact GUID for a Salesforce value (Exact_Relation_Setting__c): classifications C1-C3, sales channel SC, warehouse WH.
	 * Null when not configured.
	 */
	public static String getExactRelationId(Id adminId, String relation, String value) {
		if (String.isBlank(value)) {
			return null;
		}
		if (Util_FinancialSystem.relationIds == null) {
			Util_FinancialSystem.relationIds = new Map<Id, Map<String, Map<String, String>>>();
			for (Exact_Relation_Setting__c sett : [
					SELECT Administration__c, Classification__c, Acting_Value__c, Exact_ID__c
					FROM Exact_Relation_Setting__c WITH SYSTEM_MODE]) {
				if (!Util_FinancialSystem.relationIds.containsKey(sett.Administration__c)) {
					Util_FinancialSystem.relationIds.put(sett.Administration__c, new Map<String, Map<String, String>>());
				}
				Map<String, Map<String, String>> byType = Util_FinancialSystem.relationIds.get(sett.Administration__c);
				if (!byType.containsKey(sett.Classification__c)) {
					byType.put(sett.Classification__c, new Map<String, String>());
				}
				byType.get(sett.Classification__c).put(sett.Acting_Value__c, sett.Exact_ID__c);
			}
		}
		Map<String, Map<String, String>> byType = Util_FinancialSystem.relationIds.get(adminId);
		if (byType == null || !byType.containsKey(relation)) {
			return null;
		}
		String id = byType.get(relation).get(value);
		return String.isBlank(id) ? null : id;
	}

	// ---------------------------------------------------------------- logging

	/**
	 * Saves the Event_Log__c and the OAuth logs of the given named credentials. Call once, after all callouts.
	 */
	public static void saveLogs(List<Event_Log__c> eventLogs, Set<String> namedCredentials, String logGuid) {
		if (eventLogs != null && !eventLogs.isEmpty()) {
			Database.upsert(eventLogs, Event_Log__c.GUID__c, false, AccessLevel.SYSTEM_MODE);
		}
		if (namedCredentials != null) {
			for (String nc : namedCredentials) {
				if (String.isNotBlank(nc)) {
					Util_OAuth.getInstance(nc, logGuid).saveToken();
				}
			}
		}
	}

	// ---------------------------------------------------------------- rate limits

	public static final Decimal DEFAULT_MAX_PERCENTAGE = 90;

	// key: administration Id + purpose (the finalize credential has its own limit state)
	private static Map<String, Util_FinancialSystem.Limits> limitsByAdmin = new Map<String, Util_FinancialSystem.Limits>();

	public static Util_FinancialSystem.Limits getLimits(Subscription25__Administration__c admin) {
		return Util_FinancialSystem.getLimits(admin, CredentialPurpose.SYNC);
	}

	public static Util_FinancialSystem.Limits getLimits(Subscription25__Administration__c admin, CredentialPurpose purpose) {
		String key = admin.Id + ':' + purpose.name();
		if (!Util_FinancialSystem.limitsByAdmin.containsKey(key)) {
			Util_FinancialSystem.limitsByAdmin.put(key, new Util_FinancialSystem.Limits(admin, purpose));
		}
		return Util_FinancialSystem.limitsByAdmin.get(key);
	}

	/**
	 * Stores the rate-limit state seen in this transaction on the administrations (Daily_Limit__c,
	 * FinancialRateLimitRemaining__c, ...ResetOn__c, ...CheckedOn__c). Call once, after all callouts.
	 */
	public static void saveLimits() {
		List<Subscription25__Administration__c> toUpdate = new List<Subscription25__Administration__c>();
		Map<Id, Business_Entities__c> entityUpdates = new Map<Id, Business_Entities__c>();
		for (Util_FinancialSystem.Limits lim : Util_FinancialSystem.limitsByAdmin.values()) {
			if (lim.callsMade == 0) {
				continue;
			}
			if (lim.onEntity) {
				// FINALIZE always; SYNC when the entity has its own sync credential. One entity can hold both states.
				Business_Entities__c upd = entityUpdates.containsKey(lim.entityId) ? entityUpdates.get(lim.entityId) : new Business_Entities__c(Id = lim.entityId);
				Datetime resetOn = lim.dailyReset == null ? null : Datetime.newInstance(lim.dailyReset);
				if (lim.purpose == CredentialPurpose.FINALIZE) {
					upd.FinalizeDailyLimit__c = lim.dailyLimit;
					upd.FinalizeRateLimitRemaining__c = lim.dailyRemaining;
					upd.FinalizeRateLimitResetOn__c = resetOn;
					upd.FinalizeRateLimitCheckedOn__c = System.now();
				} else {
					upd.SyncDailyLimit__c = lim.dailyLimit;
					upd.SyncRateLimitRemaining__c = lim.dailyRemaining;
					upd.SyncRateLimitResetOn__c = resetOn;
					upd.SyncRateLimitCheckedOn__c = System.now();
				}
				entityUpdates.put(lim.entityId, upd);
				continue;
			}
			toUpdate.add(new Subscription25__Administration__c(
				Id = lim.ownerId,
				Daily_Limit__c = lim.dailyLimit,
				FinancialRateLimitRemaining__c = lim.dailyRemaining,
				FinancialRateLimitResetOn__c = lim.dailyReset == null ? null : Datetime.newInstance(lim.dailyReset),
				FinancialRateLimitCheckedOn__c = System.now()
			));
		}
		if (!toUpdate.isEmpty()) {
			Database.update(toUpdate, false, AccessLevel.SYSTEM_MODE);
		}
		if (!entityUpdates.isEmpty()) {
			Database.update(entityUpdates.values(), false, AccessLevel.SYSTEM_MODE);
		}
	}

	/**
	 * Rate-limit state of one administration. Starts from what is stored on the administration
	 * (daily check / previous batch run) and is kept up to date by Exact's X-RateLimit-* response headers.
	 * Unknown values are treated as available.
	 */
	public class Limits {
		public Integer dailyLimit;
		public Integer dailyRemaining;
		public Long dailyReset;
		public Integer minutelyRemaining;
		public Long minutelyReset;
		public Decimal maxPercentage;
		public Boolean limited = false;
		public Integer callsMade = 0;
		public CredentialPurpose purpose = CredentialPurpose.SYNC;
		// record that stores this state: the administration (SYNC) or the Business Entity (FINALIZE)
		public Id ownerId;
		public Id entityId;
		// true: the state is stored on the Business Entity (FINALIZE, or SYNC with its own FinSys_TM__c credential)
		public Boolean onEntity = false;

		public Limits(Subscription25__Administration__c admin) {
			this(admin, CredentialPurpose.SYNC);
		}

		public Limits(Subscription25__Administration__c admin, CredentialPurpose purpose) {
			this.purpose = purpose;
			this.ownerId = admin.Id;
			Decimal storedLimit = admin.Daily_Limit__c;
			Decimal storedMax = admin.FinancialRateLimitMaxPercentage__c;
			Decimal storedRemaining = admin.FinancialRateLimitRemaining__c;
			Datetime storedReset = admin.FinancialRateLimitResetOn__c;
			Business_Entities__c entity = Util_FinancialSystem.getEntity(admin.Reseller__c);
			if (purpose == CredentialPurpose.READ && entity != null && String.isNotBlank(entity.FinSys_RO__c)) {
				// own read-only Exact app = own limit; its state is not stored (only kept for this transaction), so nothing is written to the administration
				this.ownerId = null;
				storedLimit = null;
				storedMax = null;
				storedRemaining = null;
				storedReset = null;
			} else if (purpose == CredentialPurpose.FINALIZE) {
				this.entityId = entity?.Id;
				this.onEntity = entity != null;
				storedLimit = entity?.FinalizeDailyLimit__c;
				storedMax = entity?.FinalizeRateLimitMaxPercentage__c;
				storedRemaining = entity?.FinalizeRateLimitRemaining__c;
				storedReset = entity?.FinalizeRateLimitResetOn__c;
			} else if (entity != null && String.isNotBlank(entity.FinSys_TM__c)) {
				// own sync credential = own Exact app = own limit
				this.entityId = entity.Id;
				this.onEntity = true;
				storedLimit = entity.SyncDailyLimit__c;
				storedMax = entity.SyncRateLimitMaxPercentage__c;
				storedRemaining = entity.SyncRateLimitRemaining__c;
				storedReset = entity.SyncRateLimitResetOn__c;
			}
			this.dailyLimit = storedLimit == null ? Util_FinancialSystem.ASSUMED_DAILY_LIMIT : storedLimit.intValue();
			this.maxPercentage = storedMax == null ? Util_FinancialSystem.DEFAULT_MAX_PERCENTAGE : storedMax;
			// the stored remaining value only counts until its reset moment
			if (storedReset != null && storedReset > System.now() && storedRemaining != null) {
				this.dailyRemaining = storedRemaining.intValue();
				this.dailyReset = storedReset.getTime();
			}
		}

		/** True when the minutely window is exhausted (as opposed to the daily share): waiting a minute helps. */
		public Boolean isMinutelyBlocked(Integer n) {
			Long now = System.now().getTime();
			return this.minutelyRemaining != null && (this.minutelyReset == null || this.minutelyReset > now)
				&& this.minutelyRemaining - n < Util_FinancialSystem.MINUTELY_RESERVE;
		}

		/**
		 * Hard limit: true when n more calls fit at all (used for single, manual syncs).
		 */
		public Boolean hasCapacity(Integer n) {
			Long now = System.now().getTime();
			if (this.minutelyRemaining != null && (this.minutelyReset == null || this.minutelyReset > now)
					&& this.minutelyRemaining - n < 0) {
				return false;
			}
			if (this.dailyRemaining != null && (this.dailyReset == null || this.dailyReset > now)
					&& this.dailyRemaining - n < 0) {
				return false;
			}
			return true;
		}

		/**
		 * Batch budget: true when a unit of work of n calls fits while keeping the minutely reserve free
		 * and staying under maxPercentage of the daily limit.
		 */
		public Boolean hasBatchCapacity(Integer n) {
			Long now = System.now().getTime();
			if (this.minutelyRemaining != null && (this.minutelyReset == null || this.minutelyReset > now)
					&& this.minutelyRemaining - n < Util_FinancialSystem.MINUTELY_RESERVE) {
				return false;
			}
			Boolean dailyKnown = this.dailyRemaining != null && (this.dailyReset == null || this.dailyReset > now);
			if (dailyKnown && this.dailyLimit != null) {
				Integer used = this.dailyLimit - this.dailyRemaining;
				Integer allowed = (this.dailyLimit * this.maxPercentage / 100).intValue();
				if (used + n > allowed) {
					return false;
				}
			} else if (dailyKnown && this.dailyRemaining - n < Util_FinancialSystem.DAILY_RESERVE) {
				return false;
			}
			return this.hasCapacity(n);
		}

		/**
		 * Share of the daily limit used so far (0-100), or null when unknown.
		 */
		public Decimal usedPercentage() {
			if (this.dailyLimit == null || this.dailyLimit == 0 || this.dailyRemaining == null) {
				return null;
			}
			return ((this.dailyLimit - this.dailyRemaining) * 100.0 / this.dailyLimit).setScale(1);
		}

		public void register(HttpResponse res) {
			this.callsMade++;
			this.dailyLimit = Util_FinancialSystem.headerInt(res, 'X-RateLimit-Limit', this.dailyLimit);
			if (String.isBlank(res.getHeader('X-RateLimit-Remaining'))) {
				// Exact sends no counters (DE): count this call ourselves, the day ends at midnight UTC
				Long now = System.now().getTime();
				if (this.dailyReset == null || this.dailyReset <= now || this.dailyRemaining == null) {
					this.dailyRemaining = this.dailyLimit;
					this.dailyReset = Datetime.newInstanceGmt(System.now().dateGmt().addDays(1), Time.newInstance(0, 0, 0, 0)).getTime();
				}
				this.dailyRemaining = Math.max(0, this.dailyRemaining - 1);
			} else {
				this.dailyRemaining = Util_FinancialSystem.headerInt(res, 'X-RateLimit-Remaining', this.dailyRemaining);
				this.dailyReset = Util_FinancialSystem.headerLong(res, 'X-RateLimit-Reset', this.dailyReset);
			}
			this.minutelyRemaining = Util_FinancialSystem.headerInt(res, 'X-RateLimit-Minutely-Remaining', this.minutelyRemaining);
			this.minutelyReset = Util_FinancialSystem.headerLong(res, 'X-RateLimit-Minutely-Reset', this.minutelyReset);
			if (res.getStatusCode() == 429) {
				this.limited = true;
				this.minutelyRemaining = 0;
				if (this.minutelyReset == null || this.minutelyReset <= System.now().getTime()) {
					this.minutelyReset = System.now().addMinutes(1).getTime();
				}
			}
		}
	}

	private static Integer headerInt(HttpResponse res, String name, Integer fallback) {
		String v = res.getHeader(name);
		try {
			return String.isBlank(v) ? fallback : Integer.valueOf(v.trim());
		} catch (Exception e) {
			return fallback;
		}
	}

	private static Long headerLong(HttpResponse res, String name, Long fallback) {
		String v = res.getHeader(name);
		try {
			return String.isBlank(v) ? fallback : Long.valueOf(v.trim());
		} catch (Exception e) {
			return fallback;
		}
	}
}
