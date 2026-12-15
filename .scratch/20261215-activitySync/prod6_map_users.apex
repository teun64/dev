// PROD write, confirmed by user 2026-12-15: map 5 financial-system creators to Salesforce users by name
Map<String,String> map1 = new Map<String,String>{
 'Anneke Schenkhof' => 'e3d95df2-1f50-469c-929d-902a4a63a3df',
 'Bianca Jonkers' => '03339d02-c14f-49e0-999e-eac4cbc5a93d',
 'Anneke Keinemans' => '5a2e98f6-2a4c-41ed-99e7-3bc840ab2099',
 'Corné Helten' => 'e8ca6438-60b7-4add-95e1-0ddf6613bcea',
 'Jessica Hak' => '65de3750-17fd-4497-9a5c-253f4de8d6e1'};
List<User> us = [SELECT Id, Name, IsActive, Exact_ID__c FROM User WHERE Name IN :map1.keySet()];
System.debug('R found ' + us.size() + ' of 5');
if (us.size() != 5) { System.debug('R ABORT: not exactly 5 users'); return; }
for (User u : us) { System.debug('R before ' + u.Name + ' ' + u.Exact_ID__c); u.Exact_ID__c = map1.get(u.Name); }
update us;
for (User u : [SELECT Name, IsActive, Exact_ID__c FROM User WHERE Exact_ID__c != null]) System.debug('R after ' + u.Name + ' active=' + u.IsActive + ' ' + u.Exact_ID__c);
