import { LightningElement, api, track, wire } from 'lwc';
import { ShowToastEvent }                     from 'lightning/platformShowToastEvent';
import { CurrentPageReference }               from 'lightning/navigation';
import userId                                 from '@salesforce/user/Id';
import isGuestUser                            from '@salesforce/user/isGuest';
import BRANDING_URL                           from '@salesforce/resourceUrl/Branding';
import CUSTOMER_HUB_FAVICON                   from '@salesforce/resourceUrl/CustomerHubFavicon';

import getPreferences      from '@salesforce/apex/Ctrl_PreferenceCenter.getPreferences';
import savePreferences     from '@salesforce/apex/Ctrl_PreferenceCenter.savePreferences';
import getAuditHistory     from '@salesforce/apex/Ctrl_PreferenceCenter.getAuditHistory';
import getBrandTheme       from '@salesforce/apex/Ctrl_PreferenceCenter.getBrandTheme';
import getMCBrandAssets    from '@salesforce/apex/Ctrl_PreferenceCenter.getMCBrandAssets';
import getDisplayLabels    from '@salesforce/apex/Ctrl_PreferenceCenter.getDisplayLabels';
// Guest (unauthenticated) access goes through a separate, token-only Apex class — see
// Ctrl_PreferenceCenterGuest for why this can't just be extra methods on Ctrl_PreferenceCenter.
import getGuestPreferences   from '@salesforce/apex/Ctrl_PreferenceCenterGuest.getPreferences';
import saveGuestPreferences  from '@salesforce/apex/Ctrl_PreferenceCenterGuest.savePreferences';
import getGuestBrandTheme    from '@salesforce/apex/Ctrl_PreferenceCenterGuest.getBrandTheme';
import getGuestMCBrandAssets from '@salesforce/apex/Ctrl_PreferenceCenterGuest.getMCBrandAssets';
import getGuestDisplayLabels from '@salesforce/apex/Ctrl_PreferenceCenterGuest.getDisplayLabels';

const LANG_EVENTS = ['mi:languagechange', 'echoes:languagechange', 'tds:languagechange'];

// Guest messages are shown before (or without) a known Contact, so they follow the browser language, not Contact.Language__c.
// The expired-link text comes from Ctrl_PreferenceCenterGuest tagged with EXPIRED_TAG; the English text there is the fallback.
const EXPIRED_TAG = '[LINK_EXPIRED]';
const GUEST_MESSAGES = {
    en: {
        saved:    'Your preferences have been saved.',
        noToken:  'No contact token found. Please use the link from your email.',
        expired:  'This link has expired or is no longer valid. To protect your data and your privacy, links are only valid for a limited time. Please use the link in a more recent email from us. We value your security.',
        oldTitle: 'Older link',
        oldText:  'You opened an older link. For your security we renew these links regularly: please use the link in your most recent email next time.',
        unavailable: 'The selected option is not available.',
        generic:  'An unexpected error occurred.'
    },
    nl: {
        saved:    'Uw voorkeuren zijn opgeslagen.',
        noToken:  'Geen contacttoken gevonden. Gebruik de link uit uw e-mail.',
        expired:  'Deze link is verlopen of niet meer geldig. Om uw gegevens en uw privacy te beschermen zijn links beperkt geldig. Gebruik de link in een recentere e-mail van ons. Uw veiligheid is voor ons belangrijk.',
        oldTitle: 'Oudere link',
        oldText:  'U heeft een oudere link geopend. Voor uw veiligheid vernieuwen wij deze links regelmatig: gebruik de volgende keer de link in uw meest recente e-mail.',
        unavailable: 'De geselecteerde optie is niet beschikbaar.',
        generic:  'Er is een onverwachte fout opgetreden.'
    },
    de: {
        saved:    'Ihre Einstellungen wurden gespeichert.',
        noToken:  'Kein Kontakt-Token gefunden. Bitte verwenden Sie den Link aus Ihrer E-Mail.',
        expired:  'Dieser Link ist abgelaufen oder nicht mehr gültig. Zum Schutz Ihrer Daten und Ihrer Privatsphäre sind Links nur begrenzt gültig. Bitte verwenden Sie den Link in einer aktuelleren E-Mail von uns. Ihre Sicherheit ist uns wichtig.',
        oldTitle: 'Älterer Link',
        oldText:  'Sie haben einen älteren Link geöffnet. Zu Ihrer Sicherheit erneuern wir diese Links regelmäßig: Bitte verwenden Sie beim nächsten Mal den Link in Ihrer neuesten E-Mail.',
        unavailable: 'Die ausgewählte Option ist nicht verfügbar.',
        generic:  'Es ist ein unerwarteter Fehler aufgetreten.'
    },
    fr: {
        saved:    'Vos préférences ont été enregistrées.',
        noToken:  'Aucun jeton de contact trouvé. Veuillez utiliser le lien figurant dans votre e-mail.',
        expired:  'Ce lien a expiré ou n\'est plus valide. Pour protéger vos données et votre vie privée, les liens ne sont valables que pour une durée limitée. Veuillez utiliser le lien d\'un e-mail plus récent de notre part. Votre sécurité est importante pour nous.',
        oldTitle: 'Ancien lien',
        oldText:  'Vous avez ouvert un ancien lien. Pour votre sécurité, nous renouvelons régulièrement ces liens : veuillez utiliser la prochaine fois le lien de votre e-mail le plus récent.',
        unavailable: 'L\'option sélectionnée n\'est pas disponible.',
        generic:  'Une erreur inattendue s\'est produite.'
    }
};


const I18N = {
    nl: {
        save:       'Voorkeuren opslaan',
        saving:     'Bezig met opslaan…',
        showAudit:  'Auditlog tonen',
        hideAudit:  'Auditlog verbergen',
        optedIn:    'aangemeld',
        selectAllSection:   'Alles selecteren in deze sectie',
        deselectAllSection: 'Alles deselecteren in deze sectie',
        pageTitle:          'Voorkeuren',
        tagLine:            (brand) => `Beheer hoe ${brand} contact met u opneemt`,
        privacyNote: 'Voor meer informatie over hoe wij persoonsgegevens verwerken, raadpleeg de Privacyverklaring onderaan deze pagina.',
        categories: {
            MARKETING: { label: 'Marketingcommunicatie',    description: 'Blijf op de hoogte van nieuws, aanbiedingen en productaankondigingen.' },
            PRODUCT:   { label: 'Productupdates',           description: 'Ontvang informatie over verbeteringen en nieuwe functionaliteit.' },
            PARTNER:   { label: 'Partnernetwerk',           description: 'Ontvang communicatie van ons partnerecosysteem.' },
            RESEARCH:  { label: 'Onderzoek & Feedback',     description: 'Help ons onze producten en diensten te verbeteren.' },
            SERVICE:   { label: 'Essentiële communicatie',  description: 'Vereist voor de levering en beveiliging van uw diensten — kan niet worden uitgeschakeld.' }
        }
    },
    de: {
        save:       'Einstellungen speichern',
        saving:     'Wird gespeichert…',
        showAudit:  'Protokoll anzeigen',
        hideAudit:  'Protokoll verbergen',
        optedIn:    'eingewilligt',
        selectAllSection:   'Alle in diesem Abschnitt auswählen',
        deselectAllSection: 'Alle in diesem Abschnitt abwählen',
        pageTitle:          'Einstellungen',
        tagLine:            (brand) => `Verwalten Sie, wie ${brand} Sie kontaktiert`,
        privacyNote: 'Informationen zur Verarbeitung personenbezogener Daten finden Sie in der Datenschutzerklärung weiter unten auf dieser Seite.',
        categories: {
            MARKETING: { label: 'Marketingkommunikation',   description: 'Bleiben Sie über Neuigkeiten, Aktionen und Produktankündigungen informiert.' },
            PRODUCT:   { label: 'Produkt-Updates',          description: 'Erhalten Sie Informationen über Produktverbesserungen und neue Funktionen.' },
            PARTNER:   { label: 'Partnernetzwerk',          description: 'Erhalten Sie Mitteilungen aus unserem Partnerökosystem.' },
            RESEARCH:  { label: 'Forschung & Feedback',     description: 'Helfen Sie uns, unsere Produkte und Dienstleistungen zu verbessern.' },
            SERVICE:   { label: 'Wesentliche Mitteilungen', description: 'Erforderlich für die Bereitstellung und Sicherung Ihrer Dienste — kann nicht deaktiviert werden.' }
        }
    },
    fr: {
        save:       'Enregistrer les préférences',
        saving:     'Enregistrement…',
        showAudit:  'Afficher l\'historique',
        hideAudit:  'Masquer l\'historique',
        optedIn:    'abonné(s)',
        selectAllSection:   'Tout sélectionner dans cette section',
        deselectAllSection: 'Tout désélectionner dans cette section',
        pageTitle:          'Préférences',
        tagLine:            (brand) => `Gérez la façon dont ${brand} vous contacte`,
        privacyNote: 'Pour plus d\'informations sur le traitement de vos données personnelles, veuillez consulter la Déclaration de confidentialité en bas de cette page.',
        categories: {
            MARKETING: { label: 'Communications marketing',   description: 'Restez informé des actualités, promotions et annonces de produits.' },
            PRODUCT:   { label: 'Mises à jour produit',       description: 'Recevez des informations sur les améliorations et nouvelles fonctionnalités.' },
            PARTNER:   { label: 'Réseau de partenaires',      description: 'Recevez les communications de notre écosystème de partenaires.' },
            RESEARCH:  { label: 'Recherche & Retours',        description: 'Aidez-nous à améliorer nos produits et services.' },
            SERVICE:   { label: 'Communications essentielles', description: 'Nécessaires pour fournir et sécuriser vos services — ne peuvent pas être désactivées.' }
        }
    },
    en: {
        save:       'Save Preferences',
        saving:     'Saving…',
        showAudit:  'Show audit trail',
        hideAudit:  'Hide audit trail',
        optedIn:    'opted in',
        selectAllSection:   'Select all in section',
        deselectAllSection: 'Deselect all in section',
        pageTitle:          'Preferences',
        tagLine:            (brand) => `Manage how ${brand} contacts you`,
        privacyNote: 'For information about how we process personal data, please see the Privacy Statement in the footer below.',
        categories: {
            MARKETING: { label: 'Marketing Communications',        description: 'Stay informed about news, promotions and product announcements.' },
            PRODUCT:   { label: 'Product Updates',                 description: 'Receive information about product improvements and new functionality.' },
            PARTNER:   { label: 'Partner Network',                 description: 'Receive communications from our partner ecosystem.' },
            RESEARCH:  { label: 'Research & Feedback',             description: 'Help us improve our products and services.' },
            SERVICE:   { label: 'Essential Service Communications', description: 'Required to provide and secure your services — cannot be disabled.' }
        }
    }
};

const BRAND_LABELS = {
    E: 'Echoes',
    M: 'Moving Intelligence',
    T: 'TDS Ultra'
};

const CATEGORY_META = {
    MARKETING: {
        label:       'Marketing Communications',
        description: 'Stay informed about news, promotions and product announcements.',
        iconName:    'utility:email',
        order:       1
    },
    PRODUCT: {
        label:       'Product Updates',
        description: 'Receive information about product improvements and new functionality.',
        iconName:    'utility:refresh',
        order:       2
    },
    PARTNER: {
        label:       'Partner Network',
        description: 'Receive communications from our partner ecosystem.',
        iconName:    'utility:partner_fund_claim',
        order:       3
    },
    RESEARCH: {
        label:       'Research & Feedback',
        description: 'Help us improve our products and services.',
        iconName:    'utility:survey',
        order:       4
    },
    SERVICE: {
        label:       'Essential Service Communications',
        description: 'Required to provide and secure your services — cannot be disabled.',
        iconName:    'utility:shield',
        order:       5
    }
};

const TYPE_LABELS = {
    NEWSLETTER:             'Newsletter',
    PROMOTIONS:             'Promotions & Offers',
    PRODUCT_ANNOUNCEMENTS:  'Product Announcements',
    WEBINAR_INVITATIONS:    'Webinar Invitations',
    CUSTOMER_EVENTS:        'Customer Events',
    SERVICE_NOTIFICATION:   'Service Notifications',
    PLATFORM_REMINDERS:     'Platform Maintenance Notices',
    SECURITY_ALERTS:        'Security Alerts',
    THEFT_RECOVERY_ALERTS:  'Theft Recovery Alerts',
    INSURANCE_NEWSLETTER:   'Insurance Partner Updates',
    INSTALLER_UPDATES:      'Installer News & Updates',
    'DEALER  EVENTS':       'Dealer Events',
    'DEALER UPDATES':       'Dealer News & Updates',
    'DEALER PROMOTIONS':    'Dealer Promotions',
    PRODUCT_UPDATE:         'Product Updates',
    APP_UPDATES:            'Mobile App Updates',
    PLATFORM_UPDATES:       'Platform Updates',
    FEATURE_RELEASES:       'New Features',
    CUSTOMER_SURVEYS:       'Customer Surveys',
    FEEDBACK_REQUESTS:      'Product & Service Feedback Requests'
};

export default class PreferenceCenter extends LightningElement {

    /** Fixed brand for landing-page / Experience Cloud use — shows only that brand, no tabs. */
    @api brand = '';

    /**
     * recordId as a getter/setter so _contextId (the wire param) stays in sync.
     * On record pages (Contact / Case) the platform wires this automatically.
     * On Experience Cloud landing pages it is never set, so connectedCallback
     * falls back to the current user Id — Apex resolves the linked Contact.
     */
    @api
    get recordId() { return this._recordId; }
    set recordId(val) {
        this._recordId = val;
        if (val) this._contextId = val;
    }
    _recordId;

    // ── State ─────────────────────────────────────────────────────────────────
    @track _contextId   = null;   // resolved id/token — recordId, userId, or (guest) key hash
    @track _urlBrand    = '';     // brand read from URL query param (?brand=M)
    @track _prefsMap    = {};
    @track sections     = [];
    @track _activeBrand = '';
    @track isLoading    = true;
    @track isSaving     = false;
    @track hasError     = false;
    @track errorMessage = '';
    @track showToast    = false;
    @track showStaleNotice = false;
    @track showAudit    = false;
    @track contactName  = '';
    @track contactEmail = '';
    @track contactPhone = '';
    @track _channel     = '';     // channel from ?chan= URL param (email / sms / phone)
    @track _lang        = 'nl';   // driven by hub header language selector
    @track _pageRef     = null;
    @track lastAuditLabel = '';
    @track auditRows    = [];
    @track optInReason  = '';     // agent's reason for an opt-in (internal users only)
    _origEnabled        = {};     // CompositeKey -> IsEnabled__c as loaded, to detect pending opt-ins
    @track _brandTheme  = null;   // from BrandThemeConfig__mdt (+ optional MC override)

    _loadedFor           = null;   // last _contextId value actually loaded — guards duplicate loads
    _resolvedContactId   = null;   // real Contact Id — may differ from recordId on Case pages
    _showPartnerCategory = false;  // determined per-contact from Account RecordType + ACR Roles
    _hasInvalidBrand     = false;  // @api brand or ?brand= isn't one of the known catalog brands
    _sessionId = this._uuid();
    _requestId = null;
    // Server-resolved Translation Workbench text for Category/CommunicationType/Channel —
    // see Ctrl_PreferenceCenter.resolveDisplayLabels. Falls back to the hardcoded English
    // dictionaries below when a key is missing (e.g. before the first sync, or a brand-new
    // catalog value not yet synced).
    _categoryLabels = {};
    _typeLabels     = {};
    _channelLabels  = {};

    // ── Lifecycle ─────────────────────────────────────────────────────────────
    connectedCallback() {
        this._setFavicon();
        // _contextId is intentionally NOT set here for Experience Cloud pages.
        // handlePageRef fires during init and sets it from ?token= or falls back to userId,
        // then triggers the one imperative _loadPreferences() call for the resolved value.
        if (this.brand) {
            if (!this._isValidBrand(this.brand)) {
                this._setInvalidBrandError();
            } else {
                this._fetchBrandTheme(this.brand);
            }
        }
        // Changing _lang alone only re-renders the client-side I18N/CATEGORY_META/TYPE_LABELS
        // text (save button, audit toggle, etc.) — the server-resolved Category/CommunicationType
        // /Channel labels (Translation Workbench data) need a fresh fetch for the new language,
        // since they were only resolved once, for the Contact's language, at page load.
        this._langHandler = (e) => {
            const newLang = e.detail?.language || this._lang;
            if (newLang !== this._lang) {
                this._lang = newLang;
                this._loadDisplayLabels(newLang);
            }
        };
        LANG_EVENTS.forEach(k => window.addEventListener(k, this._langHandler));
        // Sync with any language already set by the hub header on the same page. Only matches
        // the company's own regional domains — every Salesforce sandbox/scratch site domain
        // (*.my.site.com, *.force.com) also ends in ".com", so a bare ".com"/".co.uk" suffix
        // check previously forced English on every sandbox regardless of the visitor's actual
        // language, silently defeating translation there (found 2026-08-25).
        try {
            const h = window.location.hostname;
            if (h.endsWith('.de')) this._lang = 'de';
            else if (h.endsWith('.fr')) this._lang = 'fr';
            else if (h.endsWith('.nl')) this._lang = 'nl';
            else if (h.endsWith('.co.uk') || h.endsWith('movingintelligence.com')) this._lang = 'en';
        } catch (_) {}
    }

    // Raw "/sfsites/c/resource/..." hrefs 404 on this site — @salesforce/resourceUrl is the
    // only reliable way to reference a static resource here (see dealerNav.js for precedent).
    _setFavicon() {
        if (typeof document === 'undefined') return;
        let link = document.querySelector("link[rel~='icon']");
        if (!link) {
            link = document.createElement('link');
            link.rel = 'icon';
            document.head.appendChild(link);
        }
        link.type = 'image/png';
        link.href = CUSTOMER_HUB_FAVICON;
    }

    disconnectedCallback() {
        if (this._langHandler) {
            LANG_EVENTS.forEach(k => window.removeEventListener(k, this._langHandler));
        }
    }

    // ── Wire ──────────────────────────────────────────────────────────────────

    @wire(CurrentPageReference)
    handlePageRef(ref) {
        this._pageRef = ref;
        if (this._hasInvalidBrand) return; // already flagged — nothing else to resolve or load

        const urlBrand = ref?.state?.brand || ref?.state?.c__brand;
        if (urlBrand && urlBrand !== this._urlBrand) {
            this._urlBrand = urlBrand;
            if (!this._isValidBrand(urlBrand)) {
                this._setInvalidBrandError();
                return;
            }
            this._fetchBrandTheme(urlBrand);
        }
        const chan = ref?.state?.chan || ref?.state?.c__chan;
        if (chan) this._channel = chan;

        // ?token= param: for guest users this is a SIGNED TOKEN (see Ctrl_PreferenceCenterGuest),
        // never a raw record Id — carrying a raw Id here would let anyone view/edit any
        // contact's preferences by guessing/reusing a Salesforce Id. For internal record pages
        // it stays a plain Id, used as an admin/support convenience to inspect a different
        // contact than the one on the current page.
        const token = ref?.state?.token || ref?.state?.c__token;
        if (isGuestUser) {
            if (token) {
                this._contextId = token;
            } else {
                this.isLoading    = false;
                this.hasError     = true;
                this.errorMessage = this._guestMsg.noToken;
            }
        } else if (!this._recordId) {
            // Experience Cloud landing page (logged-in customer): always resolve from the
            // platform-verified logged-in user. Never honor a client-supplied token here — a
            // portal user could otherwise view/edit another customer's preferences by changing
            // the URL.
            this._contextId = userId;
        } else if (token) {
            // Internal record page (Contact/Case) — token lets an internal user inspect a
            // different contact than recordId. Internal users' access is already governed by
            // their own profile/permission sets, not this component.
            this._contextId = token;
        }

        if (this._contextId && this._contextId !== this._loadedFor) {
            this._loadPreferences();
        }
    }

    /**
     * Loads preference data via an imperative Apex call — deliberately NOT @wire. Two prior
     * attempts wired getPreferences/getGuestPreferences off reactive '$prop' config values
     * (first a getter, then a dedicated @track field) and both let the wrong method fire with
     * a bad value in production. Calling explicitly removes any ambiguity about which method
     * runs and with what — the guest/auth branch below is the only thing deciding that.
     */
    async _loadPreferences() {
        const loadingFor = this._contextId;
        this.isLoading = true;
        this.hasError  = false;

        try {
            const data = await this._withColdStartRetry(() =>
                isGuestUser
                    ? getGuestPreferences({ token: loadingFor })
                    : getPreferences({ contextId: loadingFor })
            );

            this._loadedFor = loadingFor;
            this._applyPageData(data);
        } catch (error) {
            this._setError(error);
        }
    }

    /**
     * Digital Experience guest sessions can reject the very first call against a recently
     * changed/deployed Apex class with a generic "The Apex request is invalid" error — rejected
     * before Apex even runs (no server-side exception or log), self-healing on an identical
     * retry. Confirmed by hand: the failure never repeats twice in a row for the same method.
     */
    async _withColdStartRetry(fn, attempts = 2) {
        for (let attempt = 1; attempt <= attempts; attempt++) {
            try {
                return await fn();
            } catch (error) {
                const msg = (error?.body?.message || error?.message || '').toLowerCase();
                if (attempt === attempts || !msg.includes('apex request is invalid')) throw error;
                await new Promise(resolve => setTimeout(resolve, 400));
            }
        }
        return undefined;
    }

    /**
     * Re-fetches Category/CommunicationType/Channel labels for an explicit language — used
     * whenever the hub header's language switcher fires, since those labels are otherwise only
     * resolved once (for the Contact's language) when the page first loads. Deliberately does
     * NOT touch _prefsMap/sections' underlying data — only the labels rendered on top of it —
     * so it never discards any unsaved toggle changes.
     */
    async _loadDisplayLabels(lang) {
        if (!lang) return;
        try {
            const fetchLabels = isGuestUser ? getGuestDisplayLabels : getDisplayLabels;
            const labels = await this._withColdStartRetry(() => fetchLabels({ language: lang }));
            this._categoryLabels = labels?.categoryLabels || {};
            this._typeLabels     = labels?.typeLabels     || {};
            this._channelLabels  = labels?.channelLabels  || {};
            this._buildSections();
        } catch (error) {
            console.error('Failed to load display labels for language ' + lang, error);
        }
    }

    _applyPageData(data) {
        // Store the resolved Contact Id — on Case pages this differs from recordId
        this._resolvedContactId   = data.contactId;
        this._showPartnerCategory = !!data.showPartnerCategory;
        this.contactName  = data.contactName;
        this.contactEmail = data.contactEmail;
        this.contactPhone = data.contactPhone || '';
        // Contact.Language__c (resolved server-side) is authoritative once known — it works
        // regardless of which domain the link was opened from, unlike hostname sniffing.
        if (data.language) this._lang = data.language;
        // Guest opened a link from before the last token rotation: it still works, but point to the newest one.
        if (data.staleToken) this.showStaleNotice = true;
        this._categoryLabels = data.categoryLabels || {};
        this._typeLabels     = data.typeLabels     || {};
        this._channelLabels  = data.channelLabels  || {};
        // Existing saved settings are already merged by Apex into the catalog
        this._buildPrefsMap(data.preferences);
        this._buildSections();
        // Default active tab: fixed brand (prop / URL) → account's primary brand (server) →
        // Moving Intelligence (M) → first brand in the catalog. Skipped when a brand is already fixed.
        if (!this._activeBrand && !this.brand && !this._urlBrand) {
            const present = this.sections.map(sec => sec.brand);
            const wanted  = [data.defaultBrand, 'M'].find(b => b && present.includes(b));
            this._activeBrand = wanted || (present.length > 0 ? present[0] : '') || 'M';
        }
        this._setLastAuditLabel(data.lastAudit);
        this.isLoading = false;
        this.hasError  = false;
        // Load brand theme once the effective brand is known (covers internal console
        // where brand is resolved from a URL param or @api prop).
        if (!this._brandTheme) {
            const resolved = this.brand || this._urlBrand || this._activeBrand
                || (this.sections.length > 0 ? this.sections[0].brand : null)
                || 'M';
            this._fetchBrandTheme(resolved);
        }
    }

    // ── Brand tabs ────────────────────────────────────────────────────────────

    /**
     * True when the brand is fixed — either via @api prop or URL query param.
     * Hides the brand tabs and shows only the single brand.
     */
    get hasBrandProp() { return !!(this.brand || this._urlBrand); }

    /** The brand currently being displayed. */
    get effectiveBrand() {
        return this.brand || this._urlBrand || this._activeBrand;
    }

    /** Tab items derived from the unique brands in the catalog. */
    get brandTabs() {
        const seen = new Set();
        return this.sections
            .filter(s => { if (seen.has(s.brand)) return false; seen.add(s.brand); return true; })
            .map(s => {
                const logoUrl = s.brand === 'M'
                    ? `${BRANDING_URL}/Branding/2024/img/mi-logo-black-black-rgb.png`
                    : s.brand === 'E'
                        ? `${BRANDING_URL}/Branding/2026/img/echoes-logo-black-blue-rgb.png`
                        : null;
                const isTds = s.brand === 'T';
                return {
                    brand:     s.brand,
                    label:     s.brandLabel,
                    logoUrl,
                    isTds,
                    hasVisual: !!(logoUrl || isTds),
                    isActive:  s.brand === this._activeBrand,
                    cssClass:  'slds-tabs_default__item' + (s.brand === this._activeBrand ? ' slds-is-active' : '')
                };
            });
    }

    /** Label for the landing-page brand header. */
    get activeBrandLabel() {
        return BRAND_LABELS[this.effectiveBrand] || this.effectiveBrand;
    }

    /** Sections filtered to the currently active brand. */
    get visibleSections() {
        const b = this.effectiveBrand;
        const raw = b ? this.sections.filter(s => s.brand === b) : this.sections;
        const cats = this._t.categories;
        return raw.map(s => ({
            ...s,
            // Server-resolved Translation Workbench text wins — it's the source of truth this
            // component is meant to reflect; the I18N dict below is only a fallback for values
            // not yet synced (see Svc_PicklistTranslationSync).
            label:       this._categoryLabels[s.categoryKey] || cats[s.categoryKey]?.label       || s.label,
            description: cats[s.categoryKey]?.description || s.description
        }));
    }

    handleBrandTab(event) {
        event.preventDefault();
        const brand = event.currentTarget.dataset.brand;
        this._activeBrand = brand;
        this._fetchBrandTheme(brand);
    }

    // ── Derived ───────────────────────────────────────────────────────────────

    /** True when running inside an Experience Cloud site (Customer Hub or any community). */
    get isExperienceCloud() { return (this._pageRef?.type || '').startsWith('comm__'); }

    /**
     * Logo URL resolved in priority order:
     *   1. MC BrandCenter live URL (if Named Credential is configured)
     *   2. Static resource path from BrandThemeConfig__mdt
     *   3. Hardcoded fallback paths (for backward compatibility)
     */
    get brandLogoUrl() {
        if (this._brandTheme?.mcLogoUrl)     return this._brandTheme.mcLogoUrl;
        if (this._brandTheme?.logoStaticPath) return `${BRANDING_URL}/Branding/${this._brandTheme.logoStaticPath}`;
        const brand = this.effectiveBrand;
        if (brand === 'E') return `${BRANDING_URL}/Branding/2026/img/echoes-logo-black-blue-rgb.png`;
        if (brand === 'M') return `${BRANDING_URL}/Branding/2024/img/mi-logo-black-black-rgb.png`;
        return null;
    }

    /**
     * Brand tagline shown below the logo on Experience Cloud. Deliberately ignores
     * BrandThemeConfig__mdt.TagLine__c — that field has no per-language variant, so it can
     * only ever show one language regardless of the visitor. Built from the I18N dictionary
     * instead, parameterized by brand name, so it translates like every other static label.
     */
    get brandTagLine() {
        return this._t.tagLine(this.activeBrandLabel);
    }

    /**
     * Inline CSS custom properties applied to the root container.
     * Takes precedence over the static .brand-X CSS class colours — allows
     * colors from BrandThemeConfig__mdt (or MC BrandCenter) to override defaults.
     */
    get brandContainerStyle() {
        if (!this._brandTheme) return '';
        const parts = [];
        if (this._brandTheme.primaryColor) parts.push(`--brand-accent: ${this._brandTheme.primaryColor}`);
        if (this._brandTheme.accentColor)  parts.push(`--brand-secondary: ${this._brandTheme.accentColor}`);
        return parts.join('; ');
    }

    /** CSS class applied to the page container to drive brand accent colours (static fallback). */
    get brandCssClass() {
        const brand = this.effectiveBrand;
        const hub = this.isExperienceCloud ? ' is-hub' : '';
        return `pc-container${brand ? ' brand-' + brand : ''}${hub}`;
    }

    get _t() { return I18N[this._lang] || I18N.nl; }

    /** Guest message set for the visitor's browser language (nl/de/fr/en, default en). */
    get _guestMsg() {
        let tag = 'en';
        try {
            const list = (typeof navigator !== 'undefined' && (navigator.languages || [navigator.language])) || [];
            for (const l of list) {
                const code = String(l || '').toLowerCase().split('-')[0];
                if (GUEST_MESSAGES[code]) { tag = code; break; }
            }
        } catch (_) { /* default en */ }
        return GUEST_MESSAGES[tag];
    }

    get contactDisplayLine() {
        if (this._channel === 'email' || (!this._channel && this.contactEmail)) {
            return this.contactEmail || this.contactPhone;
        }
        return this.contactPhone || this.contactEmail;
    }

    get isReady()      { return !this.isLoading && !this.hasError; }
    get saveLabel()    { return this.isSaving ? this._t.saving : this._t.save; }

    /** Number of preferences switched from off to on since the page was loaded. */
    get pendingOptInCount() {
        return Object.values(this._prefsMap)
            .filter(p => p.IsEnabled__c === true && this._origEnabled[p.CompositeKey__c] !== true)
            .length;
    }

    /** Agents (internal users) must say how the customer gave consent before an opt-in is saved. */
    get requiresOptInReason() {
        return !isGuestUser && !this.isExperienceCloud && this.pendingOptInCount > 0;
    }
    get optInReasonMissing() { return this.requiresOptInReason && (this.optInReason || '').trim().length < 5; }
    /** True when any toggle differs from what was loaded (a reload resets the baseline). */
    get hasPendingChanges() {
        return Object.values(this._prefsMap)
            .some(p => (p.IsEnabled__c === true) !== (this._origEnabled[p.CompositeKey__c] === true));
    }
    // Agents cannot re-press Save while a save/reload is running or when nothing changed;
    // guests keep a pressable button (they may just want to confirm their choices).
    get saveDisabled() {
        return this.isSaving || this.isLoading || this.optInReasonMissing
            || (!isGuestUser && !this.hasPendingChanges);
    }

    /** Audit trail of the brand tab that is open — other brands' changes are not shown. */
    get visibleAuditRows() {
        const b = this.effectiveBrand;
        return (b ? this.auditRows.filter(r => r.brand === b) : this.auditRows).slice(0, 50);
    }
    get auditTitle() { return `Audit trail — ${this.activeBrandLabel} (last 50)`; }
    get auditToggleLabel() { return this.showAudit ? this._t.hideAudit : this._t.showAudit; }
    get privacyNote()      { return this._t.privacyNote; }
    get selectAllSectionLabel()   { return this._t.selectAllSection; }
    get deselectAllSectionLabel() { return this._t.deselectAllSection; }
    get pageTitleLabel()          { return this._t.pageTitle; }

    get optInLabel() {
        return `${this.selectedCount} / ${this.totalCount} ${this._t.optedIn}`;
    }

    get selectedCount() {
        return this.visibleSections
            .flatMap(s => s.items)
            .filter(i => i.checked && !i.isEssential)
            .length;
    }

    get totalCount() {
        return this.visibleSections
            .flatMap(s => s.items)
            .filter(i => !i.isEssential)
            .length;
    }

    // ── Handlers ──────────────────────────────────────────────────────────────
    handleChange(event) {
        const { compositeKey, checked } = event.detail;
        if (this._prefsMap[compositeKey]) {
            this._prefsMap = {
                ...this._prefsMap,
                [compositeKey]: { ...this._prefsMap[compositeKey], IsEnabled__c: checked }
            };
            this._buildSections();
        }
    }

    handleReasonChange(event) { this.optInReason = event.target.value; }

    handleSelectAll()   { this._setAllEnabled(true);  }
    handleDeselectAll() { this._setAllEnabled(false); }

    async handleSave() {
        this.isSaving   = true;
        this.showToast  = false;
        this._requestId = this._uuid();

        // Strip Config__r before sending back — it's a read-only relationship traversal
        // populated for display only; Apex re-derives Brand/Category/Channel/CommunicationType
        // server-side from Config__c rather than trusting anything nested here.
        const records = Object.values(this._prefsMap).map(({ Config__r, ...rest }) => rest);

        try {
            // Safe to retry on the cold-start rejection here too: it's thrown before Apex runs,
            // so a failed attempt never reaches the DML in savePreferences.
            const auditCount = await this._withColdStartRetry(() =>
                isGuestUser
                    ? saveGuestPreferences({
                        token:     this._contextId,
                        incoming:  records,
                        sessionId: this._sessionId,
                        requestId: this._requestId
                    })
                    : savePreferences({
                        contactId: this._resolvedContactId,
                        incoming:  records,
                        sessionId: this._sessionId,
                        requestId: this._requestId,
                        consentReason: this.requiresOptInReason ? this.optInReason : null
                    })
            );

            this.optInReason = '';
            await this._loadPreferences();

            this.showToast = true;
            setTimeout(() => { this.showToast = false; }, 5000);

            this.dispatchEvent(new ShowToastEvent({
                title:   'Preferences Saved',
                message: `${this.contactName}'s preferences updated. ${auditCount} change(s) logged.`,
                variant: 'success'
            }));

            if (this.showAudit) this._loadAuditHistory();

        } catch (error) {
            this._setError(error);
            this.dispatchEvent(new ShowToastEvent({
                title:   'Save Failed',
                message: this.errorMessage,
                variant: 'error',
                mode:    'sticky'
            }));
        } finally {
            this.isSaving = false;
        }
    }

    dismissToast() { this.showToast = false; }
    dismissStaleNotice() { this.showStaleNotice = false; }
    get staleTitle() { return this._guestMsg.oldTitle; }
    get staleText()  { return this._guestMsg.oldText; }
    get savedText()  { return this._guestMsg.saved; }

    async toggleAuditTrail() {
        this.showAudit = !this.showAudit;
        if (this.showAudit && this.auditRows.length === 0) {
            await this._loadAuditHistory();
        }
    }

    // ── Private helpers ───────────────────────────────────────────────────────

    /**
     * Fetches BrandThemeConfig__mdt data for the given brand code and optionally
     * enriches with live logo/color data from Marketing Cloud BrandCenter.
     * Guest users go through Ctrl_PreferenceCenterGuest — ps_miCustomerHub only grants
     * class access to that wrapper, never to Ctrl_PreferenceCenter itself.
     */
    _fetchBrandTheme(brand) {
        if (!brand) return;
        const fetchTheme  = isGuestUser ? getGuestBrandTheme    : getBrandTheme;
        const fetchAssets = isGuestUser ? getGuestMCBrandAssets : getMCBrandAssets;
        this._withColdStartRetry(() => fetchTheme({ brand }))
            .then(theme => {
                this._brandTheme = theme;
                if (theme?.mcBrandId) {
                    this._withColdStartRetry(() => fetchAssets({ mcBrandId: theme.mcBrandId }))
                        .then(mcData => {
                            if (mcData) {
                                this._brandTheme = {
                                    ...this._brandTheme,
                                    primaryColor: mcData.primaryColor || this._brandTheme.primaryColor,
                                    accentColor:  mcData.accentColor  || this._brandTheme.accentColor,
                                    mcLogoUrl:    mcData.mcLogoUrl    || null
                                };
                            }
                        })
                        .catch(() => {}); // MC not configured — silently fall back
                }
            })
            .catch(() => {}); // metadata missing — CSS class fallback remains active
    }

    _buildPrefsMap(prefs) {
        const map = {};
        const orig = {};
        (prefs || []).forEach(p => {
            map[p.CompositeKey__c]  = { ...p };
            orig[p.CompositeKey__c] = p.IsEnabled__c === true;
        });
        this._prefsMap    = map;
        this._origEnabled = orig;
    }

    _buildSections() {
        const byBrand = {};
        Object.values(this._prefsMap).forEach(p => {
            const cfg   = p.Config__r || {};
            const brand = cfg.Brand__c || '';
            const cat   = cfg.Category__c;
            if (!byBrand[brand])      byBrand[brand] = {};
            if (!byBrand[brand][cat]) byBrand[brand][cat] = [];
            byBrand[brand][cat].push({
                compositeKey: p.CompositeKey__c,
                label:        this._typeLabels[cfg.CommunicationType__c] || TYPE_LABELS[cfg.CommunicationType__c] || cfg.CommunicationType__c,
                channel:      this._channelLabels[cfg.Channel__c] || cfg.Channel__c,
                checked:      p.IsEnabled__c,
                isEssential:  cat === 'SERVICE',
                legalBasis:   p.LegalBasis__c
            });
        });

        const sections = [];
        Object.keys(byBrand).sort().forEach(brand => {
            Object.keys(CATEGORY_META)
                .filter(cat => byBrand[brand][cat])
                .filter(cat => cat !== 'PARTNER' || this._showPartnerCategory)
                .sort((a, b) => CATEGORY_META[a].order - CATEGORY_META[b].order)
                .forEach(cat => {
                    sections.push({
                        key:         brand + '_' + cat,
                        brand:       brand,
                        brandLabel:  BRAND_LABELS[brand] || brand,
                        categoryKey: cat,
                        label:       this._categoryLabels[cat] || CATEGORY_META[cat].label,
                        description: CATEGORY_META[cat].description,
                        iconName:    CATEGORY_META[cat].iconName,
                        isEssential: cat === 'SERVICE',
                        items:       byBrand[brand][cat]
                    });
                });
        });
        this.sections = sections;
    }

    /** Select/deselect all non-essential items in the currently visible brand only. */
    _setAllEnabled(val) {
        const visibleKeys = new Set(
            this.visibleSections.flatMap(s => s.items).map(i => i.compositeKey)
        );
        const updated = {};
        Object.entries(this._prefsMap).forEach(([key, p]) => {
            if (visibleKeys.has(key) && p.Config__r?.Category__c !== 'SERVICE') {
                updated[key] = { ...p, IsEnabled__c: val };
            } else {
                updated[key] = p;
            }
        });
        this._prefsMap = updated;
        this._buildSections();
    }

    _setLastAuditLabel(audit) {
        if (!audit) { this.lastAuditLabel = ''; return; }
        const d   = new Date(audit.EventTimestamp__c);
        const fmt = d.toLocaleDateString('en-GB', { day:'2-digit', month:'short', year:'numeric' });
        const who = audit.Changed_By__r?.Name || 'an agent';
        this.lastAuditLabel = `Last updated by ${who} on ${fmt} via ${audit.Change_Source__c}`;
    }

    async _loadAuditHistory() {
        try {
            const rows = await getAuditHistory({ contactId: this._resolvedContactId, limitRows: 300 });
            this.auditRows = (rows || []).map(r => ({
                id:           r.Id,
                timestamp:    r.EventTimestamp__c
                    ? new Date(r.EventTimestamp__c).toLocaleString('en-GB')
                    : '',
                type:         this._typeLabels[r.CommunicationType__c] || TYPE_LABELS[r.CommunicationType__c] || r.CommunicationType__c,
                channel:      r.Channel__c,
                brand:        r.Brand__c,
                oldVal:       r.Old_Value__c ? 'Enabled' : 'Disabled',
                newVal:       r.New_Value__c ? 'Enabled' : 'Disabled',
                changed:      r.Changed_By__r?.Name || '—',
                source:       r.Change_Source__c,
                reason:       r.Change_Reason__c,
                isOverride:   r.IsAdminOverride__c,
                overrideNote: r.OverrideReason__c,
                consent:      r.Consent_Reason__c || ''
            }));
        } catch (e) {
            console.error('Audit load failed', e);
        }
    }

    _setError(error) {
        this.isLoading    = false;
        this.hasError     = true;
        const raw = error?.body?.message || error?.message || '';
        this.errorMessage = raw.includes(EXPIRED_TAG) ? this._guestMsg.expired : (raw || this._guestMsg.generic);
    }

    /** Only M, E, T are real catalog brands — anything else (typo'd or stale ?brand= link) is invalid. */
    _isValidBrand(brand) {
        return !!BRAND_LABELS[brand];
    }

    _setInvalidBrandError() {
        this._hasInvalidBrand = true;
        this.isLoading        = false;
        this.hasError         = true;
        this.errorMessage     = this._guestMsg.unavailable;
    }

    _uuid() {
        return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, c => {
            const r = Math.random() * 16 | 0;
            return (c === 'x' ? r : (r & 0x3 | 0x8)).toString(16);
        });
    }
}
