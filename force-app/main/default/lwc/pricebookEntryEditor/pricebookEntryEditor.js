import { LightningElement, api, wire, track } from 'lwc';
import { getRecord } from 'lightning/uiRecordApi';
import updateListPrice from '@salesforce/apex/Ctrl_PricebookEntryEditor.updateListPrice';
import countAffectedPriceAgreements from '@salesforce/apex/Ctrl_PricebookEntryEditor.countAffectedPriceAgreements';

const LARGE_CHANGE_PCT = 10;

const FIELDS = [
    'PricebookEntry.UnitPrice',
    'PricebookEntry.CurrencyIsoCode'
];

export default class PricebookEntryEditor extends LightningElement {
    @api recordId;

    oldPrice;
    newPrice;
    currencyIsoCode;
    
    @track isOpen = true;
    @track showSuccess = false;
    @track errorMessage;
    @track showConfirm = false;
    @track isSaving = false;
    @track isLoadingImpact = false;
    affectedCount;
    inactiveCount;

    @wire(getRecord, { recordId: '$recordId', fields: FIELDS })
    wiredPbe({ data, error }) {
        if (data) {
            this.oldPrice = data.fields.UnitPrice.value;
            this.newPrice = this.oldPrice;
            this.currencyIsoCode = data.fields.CurrencyIsoCode.value;
        }
        if (error) {
            // optional: handle error
            console.error(error);
        }
    }

    toggleSection() {
        this.isOpen = !this.isOpen;
        this.template
            .querySelector('.slds-section')
            .classList.toggle('slds-is-open', this.isOpen);
    }

    handleChange(event) {
        const value = Number(event.target.value);

        if (value < 0) {
            event.target.setCustomValidity('Price cannot be negative');
        } else {
            event.target.setCustomValidity('');
        }
        
        this.newPrice = value;
        this.errorMessage = null;
        event.target.reportValidity();
    }

    get isUpdateDisabled() {
        return (
            this.newPrice === null ||
            this.newPrice < 0 ||
            this.newPrice === this.oldPrice ||
            this.isSaving
        );
    }

    get newLabel() {
        return this.currencyIsoCode ? `New Price (${this.currencyIsoCode})`: 'New Price';
    }

    get changeAmount() {
        return this.newPrice - this.oldPrice;
    }

    get changePercent() {
        return this.oldPrice ? (this.changeAmount / this.oldPrice) * 100 : null;
    }

    get changePercentLabel() {
        const pct = this.changePercent;
        if (pct === null) {
            return '';
        }
        return `${pct > 0 ? '+' : ''}${pct.toFixed(2)}%`;
    }

    get isLargeChange() {
        const pct = this.changePercent;
        return this.changeAmount < 0 || (pct !== null && Math.abs(pct) > LARGE_CHANGE_PCT);
    }

    get largeChangeText() {
        return this.changeAmount < 0
            ? 'This is a price decrease.'
            : `This is an increase of more than ${LARGE_CHANGE_PCT}%.`;
    }

    get hasInactive() {
        return this.inactiveCount > 0;
    }

    get hasAffected() {
        return this.affectedCount > 0;
    }

    get isConfirmDisabled() {
        return this.isSaving || this.isLoadingImpact;
    }

    // Update button: show the confirmation, nothing is saved yet
    handleUpdate() {
        this.errorMessage = null;
        this.affectedCount = undefined;
        this.inactiveCount = undefined;
        this.showConfirm = true;
        this.isLoadingImpact = true;

        countAffectedPriceAgreements({ pricebookEntryId: this.recordId })
            .then(impact => {
                this.affectedCount = impact.active;
                this.inactiveCount = impact.inactive;
            })
            .catch(error => {
                this.errorMessage = this.extractErrorMessage(error);
                this.showConfirm = false;
            })
            .finally(() => {
                this.isLoadingImpact = false;
            });
    }

    // Back button in the confirmation: nothing saved
    handleBack() {
        this.showConfirm = false;
    }

    // Cancel button: reset the input to the current price
    handleCancel() {
        this.newPrice = this.oldPrice;
        this.errorMessage = null;
        this.showConfirm = false;
    }

    handleConfirm() {
        this.isSaving = true;

        updateListPrice({
            pricebookEntryId: this.recordId,
            newPrice: this.newPrice
        })
        .then(() => {
            // Sync prices → disables button
            this.oldPrice = Number(this.newPrice);
            this.newPrice = this.oldPrice;
            this.showConfirm = false;

            // Inline success
            this.showSuccess = true;

            // eslint-disable-next-line @lwc/lwc/no-async-operation
            setTimeout(() => {
                this.showSuccess = false;
            }, 5000);
        })
        .catch(error => {
            this.showConfirm = false;
            this.errorMessage = this.extractErrorMessage(error);
            console.error(error);
        })
        .finally(() => {
            this.isSaving = false;
        });
    }

    extractErrorMessage(error) {
        if (error?.body?.message) {
            return error.body.message;
        }
            
        return 'An unexpected error occurred, please try again later.';
    }
}
