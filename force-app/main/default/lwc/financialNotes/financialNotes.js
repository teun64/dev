import { LightningElement, api } from 'lwc';
import getNotes from '@salesforce/apex/Ctrl_FinancialNotes.getNotes';

const PAGE_SIZE = 20;

export default class FinancialNotes extends LightningElement {
    @api recordId;

    notes = [];
    hasMore = false;
    loading = true;
    error;

    connectedCallback() {
        this.load(true);
    }

    load(reset) {
        this.loading = true;
        this.error = undefined;
        const offset = reset ? 0 : this.notes.length;
        getNotes({ accountId: this.recordId, offset, pageSize: PAGE_SIZE })
            .then((page) => {
                const rows = page.notes.map((n) => ({
                    ...n,
                    paragraphs: (n.text || '').split('\n').map((t, i) => ({ key: n.id + '-' + i, t })),
                    hasMeta: !!(n.contact || n.status || n.executionDate)
                }));
                this.notes = reset ? rows : this.notes.concat(rows);
                this.hasMore = page.hasMore;
            })
            .catch((e) => {
                this.error = e?.body?.message || e?.message || 'Unknown error';
            })
            .finally(() => {
                this.loading = false;
            });
    }

    get isEmpty() {
        return !this.loading && !this.error && this.notes.length === 0;
    }

    handleRefresh() {
        this.load(true);
    }

    handleMore() {
        this.load(false);
    }
}
