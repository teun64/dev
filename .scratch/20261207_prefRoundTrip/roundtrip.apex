// acc only, fully rolled back: save an opt-in, reload, check the reload returns the saved state.
Savepoint sp = Database.setSavepoint();
try {
    Contact c = [SELECT Id FROM Contact WHERE Email LIKE '%.invalid' LIMIT 1];
    Ctrl_PreferenceCenter.PreferencePageData d1 = Ctrl_PreferenceCenter.getPreferences(c.Id);
    CommunicationPreference__c target;
    for (CommunicationPreference__c p : d1.preferences) {
        if (p.IsEnabled__c != true && p.Config__r != null && p.Config__r.Category__c != 'SERVICE') { target = p; break; }
    }
    System.debug('RT contact ' + c.Id + ' rows ' + d1.preferences.size() + ' target ' + (target == null ? 'none' : target.CompositeKey__c));
    if (target != null) {
        target.IsEnabled__c = true;
        Integer n = Ctrl_PreferenceCenter.savePreferences(c.Id, d1.preferences, 'rt', 'rt1', 'round-trip test, rolled back');
        Ctrl_PreferenceCenter.PreferencePageData d2 = Ctrl_PreferenceCenter.getPreferences(c.Id);
        Boolean isOn = false;
        for (CommunicationPreference__c p : d2.preferences) {
            if (p.CompositeKey__c == target.CompositeKey__c) isOn = p.IsEnabled__c == true;
        }
        System.debug('RT audits ' + n + ' reloadShowsEnabled ' + isOn);
    }
} finally {
    Database.rollback(sp);
}
