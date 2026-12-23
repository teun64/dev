public without sharing class Ctrl_PricebookEntryEditor {
    public static Boolean eventPublished;

    // Safety net behind the UI: a single update may not change the price by more than this percentage
    @TestVisible private static final Decimal MAX_CHANGE_PERCENT = 50;

    @AuraEnabled
    public static void updateListPrice(
        Id pricebookEntryId,
        Decimal newPrice
    ) {
        eventPublished = false;

        validatePrice(newPrice);
 
        PricebookEntry pbe = [
            SELECT Id, UnitPrice, CurrencyIsoCode
            FROM PricebookEntry
            WHERE Id = :pricebookEntryId
            LIMIT 1
            FOR UPDATE
        ];

        Decimal oldPrice = pbe.UnitPrice;

        if (newPrice == oldPrice) {
            return; // no-op update
        }
        
        validateChange(oldPrice, newPrice);

        pbe.UnitPrice = newPrice;
        update pbe;

        // Publish platform event
        Internal__e evt =
            new Internal__e(
                Record__c = pbe.Id,
                Object__c = 'PricebookEntry',
                Action__c = 'PriceAgreements',
                ChangedBy__c = UserInfo.getUserId()
            );

        Database.SaveResult sr = EventBus.publish(evt);
        eventPublished = sr.isSuccess();

        if (!eventPublished) {
            rollbackPrice(pbe, oldPrice);
        }

        logPriceChange(pbe, oldPrice, newPrice);
    }

    // Number of price agreements the price change will recalculate: same filter as
    // afl_PricebookEntry_PriceAgreements (fixed price, active, same product, reseller and type)
    @AuraEnabled
    public static Integer countAffectedPriceAgreements(Id pricebookEntryId) {
        List<PricebookEntry> pbes = [
            SELECT Product2Id, Pricebook2.Reseller__c, Pricebook2.Type__c
            FROM PricebookEntry
            WHERE Id = :pricebookEntryId
            LIMIT 1
        ];

        if (pbes.isEmpty()) {
            return 0;
        }

        PricebookEntry pbe = pbes[0];

        return [
            SELECT COUNT()
            FROM Product_Discount__c
            WHERE Product__c = :pbe.Product2Id
            AND isFixedPrice__c = true
            AND IsActive__c = true
            AND FinancialEntity__c = :pbe.Pricebook2.Reseller__c
            AND PriceAgreementType__c = :pbe.Pricebook2.Type__c
        ];
    }

    // --------------------------------------------------------------------------------------------
    // Helper methods
    // --------------------------------------------------------------------------------------------
    private static void validatePrice(Decimal newPrice) {
        if ((newPrice == null) || (newPrice < 0)) {
            throwAuraException('Price must be 0 or higher');
        }
    }

    private static void validateChange(Decimal oldPrice, Decimal newPrice) {
        if (oldPrice != null && oldPrice > 0
            && Math.abs(newPrice - oldPrice) / oldPrice * 100 > MAX_CHANGE_PERCENT) {
            throwAuraException('A list price change of more than ' + MAX_CHANGE_PERCENT + '% is not allowed, please check the new price');
        }
    }

    // Trace of who changed which list price: a failing log never blocks the price update
    private static void logPriceChange(PricebookEntry pbe, Decimal oldPrice, Decimal newPrice) {
        try {
            insert new Event_Log__c(
                GUID__c = Util_System.generateGUID(),
                Type__c = 'INTERNAL',
                Object__c = 'PricebookEntry',
                Action__c = 'ListPriceChange',
                Related_Record_Id__c = pbe.Id,
                Status__c = 'Success',
                Message__c = JSON.serialize(new Map<String, Object>{
                    'pricebookEntryId' => pbe.Id,
                    'currency' => pbe.CurrencyIsoCode,
                    'oldPrice' => oldPrice,
                    'newPrice' => newPrice,
                    'changedBy' => UserInfo.getUserId(),
                    'priceAgreementsAffected' => countAffectedPriceAgreements(pbe.Id)
                })
            );
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'List price change log failed: ' + e.getMessage());
        }
    }

    private static void rollbackPrice(PricebookEntry pbe, Decimal oldPrice) {
        pbe.UnitPrice = oldPrice;
        update pbe;

        throwAuraException('Platform Event publish failed, price update rolled back');
    }

    private static void throwAuraException(String message) {
        throw new AuraHandledException(message);
    }
}
