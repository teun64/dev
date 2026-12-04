import { LightningElement, api, wire } from 'lwc';
import hasAccess from '@salesforce/apex/Ctrl_FinancialOpenItems.hasAccess';
import getOpenItems from '@salesforce/apex/Ctrl_FinancialOpenItems.getOpenItems';

const COLUMNS = [
    { label: 'Invoice', fieldName: 'invoiceNumber', type: 'text', initialWidth: 100 },
    { label: 'Description', fieldName: 'description', type: 'text' },
    { label: 'Invoice date', fieldName: 'invoiceDate', type: 'date-local', initialWidth: 120 },
    { label: 'Due date', fieldName: 'dueDate', type: 'date-local', initialWidth: 120 },
    { label: 'Open amount', fieldName: 'amount', type: 'number', typeAttributes: { minimumFractionDigits: 2, maximumFractionDigits: 2 }, cellAttributes: { alignment: 'right' }, initialWidth: 120 },
    { label: 'Days overdue', fieldName: 'daysOverdue', type: 'number', cellAttributes: { alignment: 'right', class: { fieldName: 'overdueClass' } }, initialWidth: 120 }
];

export default class FinancialOpenItems extends LightningElement {
    @api recordId;

    columns = COLUMNS;
    allowed = false;
    loading = true;
    error;
    result;
    expanded = false;

    @wire(hasAccess)
    wiredAccess({ data, error }) {
        if (data === true) {
            this.allowed = true;
            this.load();
        } else if (data === false || error) {
            this.allowed = false;
            this.loading = false;
        }
    }

    load() {
        this.loading = true;
        this.error = undefined;
        getOpenItems({ accountId: this.recordId })
            .then((res) => {
                this.result = res;
                // open the table right away when something is overdue
                this.expanded = res.overdueCount > 0;
            })
            .catch((e) => {
                this.error = e?.body?.message || e?.message || 'Unknown error';
            })
            .finally(() => {
                this.loading = false;
            });
    }

    handleRefresh() {
        this.load();
    }

    handleToggle() {
        this.expanded = !this.expanded;
    }

    get rows() {
        return (this.result?.items || []).map((i, idx) => ({ ...i, key: `${i.entryNumber || i.invoiceNumber || 'x'}-${idx}`, overdueClass: i.daysOverdue > 0 ? 'slds-text-color_error' : '' }));
    }

    get title() {
        return this.isOk ? `Open items (${this.result.count})` : 'Open items';
    }

    get isOk() {
        return this.result?.status === 'OK';
    }

    get hasItems() {
        return this.isOk && this.result.count > 0;
    }

    get infoMessage() {
        return this.result && !this.isOk ? this.result.message : undefined;
    }

    get badgeClass() {
        if (!this.isOk) {
            return 'slds-badge';
        }
        if (this.result.overdueCount > 0) {
            return 'slds-badge slds-theme_error';
        }
        return this.result.count > 0 ? 'slds-badge slds-theme_warning' : 'slds-badge slds-theme_success';
    }

    get summary() {
        if (!this.isOk) {
            return 'Not available';
        }
        if (this.result.count === 0) {
            return 'No open items';
        }
        const amount = new Intl.NumberFormat(undefined, { style: 'currency', currency: this.result.currencyCode || 'EUR' }).format(this.result.total);
        const overdue = this.result.overdueCount > 0 ? `, ${this.result.overdueCount} overdue (oldest ${this.result.oldestOverdueDays} days)` : '';
        return `${this.result.count} open, ${amount}${overdue}`;
    }

    get toggleLabel() {
        return this.expanded ? 'Hide invoices' : 'Show invoices';
    }

    get fetchedLabel() {
        return this.result?.fetchedAt ? `Read live from the financial system at ${new Date(this.result.fetchedAt).toLocaleTimeString()}` : '';
    }
}
