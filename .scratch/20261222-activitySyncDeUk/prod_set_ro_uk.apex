Business_Entities__c be = [SELECT Id, Reseller__c, FinSys_RO__c FROM Business_Entities__c WHERE Reseller__c = '6' LIMIT 1];
System.debug('SETRO before=' + be.FinSys_RO__c);
be.FinSys_RO__c = 'nc_FinSysRO_UK';
update be;
System.debug('SETRO after=' + [SELECT FinSys_RO__c FROM Business_Entities__c WHERE Id = :be.Id].FinSys_RO__c);
