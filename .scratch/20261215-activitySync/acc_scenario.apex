// ACC test scenario: synthetic notes (subject starts with TEST) on the acc test accounts, no callout
Subscription25__Administration__c admin = [SELECT Id, Name, Reseller__c, Subscription25__Twinfield_Company_Code__c FROM Subscription25__Administration__c WHERE Reseller__c = '1' LIMIT 1];
Long now = Datetime.now().getTime();
Long day = 86400000L;
Boolean dry = false; // set true for a dry run
List<Map<String, Object>> rows = new List<Map<String, Object>>{
 new Map<String, Object>{'ID'=>'a0000000-0000-4000-8000-000000000001','Subject'=>'TEST 1 actieve gebruiker + contact','Notes'=>'Regel 1' + '\n' + 'Regel 2 met <b>tekens</b> & "quotes"','Account'=>'1ce217f6-95e0-46d6-b5a2-90fefa73ae91','Contact'=>'8cbe8634-6a14-433d-b905-627e77c8000b','ContactFullName'=>'Tim Towbar','Creator'=>'d53e20c0-1562-4505-a846-b9be834131c1','CreatorFullName'=>'Tim Salimans','Created'=>'/Date(' + (now - 5*day) + ')/','StatusDescription'=>'Gerealiseerd'},
 new Map<String, Object>{'ID'=>'a0000000-0000-4000-8000-000000000002','Subject'=>'TEST 2 inactieve gebruiker + contact','Notes'=>'Notitie van een inactieve medewerker','Account'=>'42402824-1626-4dd2-9208-309dd6ba0951','Contact'=>'4d377d05-bc3e-4aac-a48b-8fdce03386f1','ContactFullName'=>'Herbert Cool','Creator'=>'e3d95df2-1f50-469c-929d-902a4a63a3df','CreatorFullName'=>'Anneke van Schenkhof','Created'=>'/Date(' + (now - 30*day) + ')/','StatusDescription'=>'Gerealiseerd'},
 new Map<String, Object>{'ID'=>'a0000000-0000-4000-8000-000000000003','Subject'=>'TEST 3 onbekende gebruiker, geen contact','Notes'=>'Creator is niet gekoppeld','Account'=>'77264fe1-81d5-4a32-9f69-d067723449ec','Creator'=>'99999999-0000-4000-8000-000000000009','CreatorFullName'=>'Onbekende Medewerker','Created'=>'/Date(' + (now - 60*day) + ')/','StatusDescription'=>'Open'},
 new Map<String, Object>{'ID'=>'a0000000-0000-4000-8000-000000000004','Subject'=>'TEST 4 onbekend account','Notes'=>'Hoort nergens','Account'=>'88888888-0000-4000-8000-000000000008','AccountName'=>'Bestaat niet','Creator'=>'d53e20c0-1562-4505-a846-b9be834131c1','CreatorFullName'=>'Tim Salimans','Created'=>'/Date(' + (now - 10*day) + ')/'},
 new Map<String, Object>{'ID'=>'a0000000-0000-4000-8000-000000000005','Subject'=>'TEST 5 lange titel ' + 'x'.repeat(300),'Account'=>'1ce217f6-95e0-46d6-b5a2-90fefa73ae91','Creator'=>'d53e20c0-1562-4505-a846-b9be834131c1','CreatorFullName'=>'Tim Salimans','Created'=>'/Date(' + (now - 89*day) + ')/'},
 new Map<String, Object>{'ID'=>'a0000000-0000-4000-8000-000000000006','Subject'=>'TEST 6 vandaag','Notes'=>'Net aangemaakt','Account'=>'1ce217f6-95e0-46d6-b5a2-90fefa73ae91','Creator'=>'d53e20c0-1562-4505-a846-b9be834131c1','CreatorFullName'=>'Tim Salimans','Created'=>'/Date(' + (now - 60000) + ')/','StatusDescription'=>'Gerealiseerd'}
};
Util_FinancialSystemActivity.Result r1 = Util_FinancialSystemActivity.importRows(admin, rows, dry);
System.debug('R run1 ' + r1 + ' unmatchedAcc=' + r1.unmatchedAccounts + ' unmatchedUsers=' + r1.unmatchedUsers + ' errors=' + r1.saveErrors);
Util_FinancialSystemActivity.Result r2 = Util_FinancialSystemActivity.importRows(admin, rows, dry);
System.debug('R run2 (duplicates expected) ' + r2);
System.debug('R startDate ' + Util_FinancialSystemActivity.startDate());
for (FeedItem f : [SELECT Parent.Name, Title, CreatedDate, CreatedBy.Name, CreatedBy.IsActive, Type FROM FeedItem WHERE Title LIKE 'Gespreksnotitie: TEST%' ORDER BY CreatedDate]) System.debug('R feed ' + f.CreatedDate + ' | ' + f.Parent.Name + ' | ' + f.CreatedBy.Name + ' | ' + f.Title.left(50) + ' | len=' + f.Title.length());
