List<User> us = [SELECT Id, Name, IsActive FROM User WHERE FinancialIdUser__c IN ('09debefc-bc74-4207-a96b-35417785c315','23f4bed8-3dfe-4073-8636-243a4d409d76')];
System.debug('R found ' + us.size());
if (us.size() != 5) { System.debug('R ABORT'); return; }
for (User u : us) { if (u.IsActive) { System.debug('R ABORT active ' + u.Name); return; } u.FinancialIdUser__c = null; }
update us;
System.debug('R cleared ' + us.size());
