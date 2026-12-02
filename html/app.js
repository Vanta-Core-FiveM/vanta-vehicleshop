// vanta-vehicleshop page: the showroom catalog, offers, the finance desk and the test drive timer.
// Prices and finance figures shown here are only previews: the server works out and checks every one.
(() => {
    const IN_GAME = typeof window.GetParentResourceName === 'function';
    const $ = (s) => document.querySelector(s);
    const esc = (t) => String(t ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const money = (n) => '$' + Math.round(Number(n) || 0).toLocaleString('en-US');
    const KIND = { sale: 'Purchase', finance: 'Financed purchase', testdrive: 'Test drive', transfer: 'Vehicle transfer' };

    const post = (event, data) =>
        IN_GAME
            ? fetch(`https://${GetParentResourceName()}/${event}`, { method: 'POST', body: JSON.stringify(data || {}) })
                .then((r) => r.json())
                .catch(() => ({ error: 'failed', message: 'Something went wrong' }))
            : Promise.resolve(window.ShopPreview(event, data || {}));

    let toastTimer;
    function toast(text, ok) {
        const el = $('#toast');
        el.textContent = text;
        el.className = `toast ${ok ? 'ok' : 'err'}`;
        clearTimeout(toastTimer);
        toastTimer = setTimeout(() => el.classList.add('is-hidden'), 3200);
    }
    const done = (res, okText) => {
        if (!res || res.error) {
            toast((res && res.message) || 'Something went wrong', false);
            return false;
        }
        if (okText) toast(okText, true);
        return true;
    };
    const close = () => post('close');

    // ══ Catalog ═══════════════════════════════════════════════════════════
    const S = { data: null, cat: 'all', make: '', search: '', selected: null, customer: '' };

    function minDown(v) { return Math.ceil(v.price * S.data.finance.minDown / 100); }

    function filtered() {
        const q = S.search.trim().toLowerCase();
        const list = S.data.vehicles.filter((v) =>
            (S.cat === 'all' || v.category === S.cat) &&
            (!S.make || v.brand === S.make) &&
            (!q || `${v.brand} ${v.name} ${v.model}`.toLowerCase().includes(q)));
        return list.sort((a, b) => (S.data.options.sortByName ? `${a.brand} ${a.name}`.localeCompare(`${b.brand} ${b.name}`) : a.price - b.price));
    }

    function renderFilters() {
        const cats = [...new Set(S.data.vehicles.map((v) => v.category))].sort();
        const hideCats = cats.length <= 1 && S.data.options.hideOneCategory;
        $('#cats').classList.toggle('is-hidden', hideCats);
        $('#cats').innerHTML = ['all', ...cats].map((c) => `<button type="button" data-cat="${esc(c)}" class="${c === S.cat ? 'is-active' : ''}">${c === 'all' ? 'All' : esc(c)}</button>`).join('');
        const makes = [...new Set(S.data.vehicles.map((v) => v.brand).filter(Boolean))].sort();
        $('#make').classList.toggle('is-hidden', !S.data.options.filterByMake);
        $('#make').innerHTML = `<option value="">All makes</option>` + makes.map((m) => `<option value="${esc(m)}" ${m === S.make ? 'selected' : ''}>${esc(m)}</option>`).join('');
    }

    function renderList() {
        const list = filtered();
        $('#list').innerHTML = list.length
            ? list.map((v) => `<button type="button" class="car ${S.selected === v.model ? 'is-active' : ''}" data-model="${esc(v.model)}">
                <small>${esc(v.brand)} · ${esc(v.category)}</small><strong>${esc(v.name)}</strong><span class="price">${money(v.price)}</span>
                ${S.data.display === v.model ? '<span class="pill green">On display here</span>' : ''}</button>`).join('')
            : '<div class="empty">No vehicles match.</div>';
    }

    function financeBox(v, forCustomer) {
        const max = S.data.finance.maxPayments;
        const opts = Array.from({ length: max }, (_, i) => `<option value="${i + 1}" ${i + 1 === Math.min(12, max) ? 'selected' : ''}>${i + 1}</option>`).join('');
        return `<div class="box">
            <h3>${forCustomer ? 'Sell on finance' : 'Finance'}</h3>
            <div class="row">
                <label class="field"><span>Down payment (min ${money(minDown(v))})</span><input type="number" id="down" min="${minDown(v)}" max="${v.price - 1}" step="1" value="${minDown(v)}"></label>
                <label class="field"><span>Payments</span><select id="payments">${opts}</select></label>
            </div>
            <div class="calc"><span>Each payment</span><b id="each"></b></div>
            <div class="note">One payment every ${esc(S.data.finance.intervalHours)} h. Missed payments end in repossession.</div>
            <button type="button" class="btn ${forCustomer ? '' : 'primary'}" data-act="${forCustomer ? 'offer-finance' : 'finance'}">${forCustomer ? 'Offer on finance' : 'Finance'}</button>
        </div>`;
    }

    function updateCalc() {
        const v = S.data && S.data.vehicles.find((x) => x.model === S.selected);
        const down = $('#down'), pay = $('#payments'), each = $('#each');
        if (!v || !down || !pay || !each) return;
        const bal = Math.max(0, v.price - (Number(down.value) || 0));
        each.textContent = money(Math.ceil(bal / (Number(pay.value) || 1)));
    }

    function renderDetail() {
        const v = S.data.vehicles.find((x) => x.model === S.selected);
        const d = S.data;
        if (!v) {
            $('#detail').innerHTML = '<div class="note">Pick a vehicle to see its price, finance options and test drive.</div>';
            return;
        }
        const head = `<div><div class="brand">${esc(v.brand)} · ${esc(v.category)}</div><h2>${esc(v.name)}</h2></div>
            <div class="big">${money(v.price)}</div>
            <div class="row">
                <button type="button" class="btn" data-act="display" ${d.type === 'managed' && !d.dealer ? 'disabled' : ''}>Put on display</button>
            </div>`;
        let body = '';
        if (d.type === 'free-use') {
            body = `<div class="box"><h3>Buy</h3>
                    <div class="note">Paid from cash, or your bank when cash isn't enough.</div>
                    <div class="row"><button type="button" class="btn" data-act="testdrive">Test drive (${esc(d.testDriveMinutes)} min)</button>
                    <button type="button" class="btn primary" data-act="buy">Buy</button></div></div>
                ${financeBox(v, false)}`;
        } else if (d.staff) {
            const customers = d.customers.map((c) => `<option value="${esc(c.id)}" ${String(c.id) === String(S.customer) ? 'selected' : ''}>${esc(c.name)} (#${esc(c.id)})</option>`).join('');
            body = `<div class="box"><h3>Dealer</h3>
                    <div class="row"><span class="pill ${d.dealer ? 'green' : 'red'}">${d.dealer ? 'On duty' : 'Off duty'}</span><button type="button" class="btn small" data-act="duty">${d.onduty ? 'Clock out' : 'Clock in'}</button></div>
                    <label class="field"><span>Customer (standing next to you)</span>
                        <select id="customer">${customers || '<option value="">Nobody close by</option>'}</select></label>
                    <div class="row"><button type="button" class="btn small" data-act="refresh">Refresh</button></div>
                    <div class="row"><button type="button" class="btn" data-act="offer-testdrive" ${d.dealer ? '' : 'disabled'}>Offer test drive</button>
                    <button type="button" class="btn primary" data-act="offer-sale" ${d.dealer ? '' : 'disabled'}>Sell</button></div>
                    <div class="note">The customer accepts or declines on their screen. You earn the commission when they accept.</div></div>
                ${d.dealer ? financeBox(v, true) : ''}`;
        } else {
            body = '<div class="box"><h3>Buy</h3><div class="note">This shop sells through its staff. Ask a dealer for a test drive or an offer.</div></div>';
        }
        $('#detail').innerHTML = head + body;
        updateCalc();
    }

    function renderShop() {
        const d = S.data;
        $('#shopLabel').textContent = d.label || 'Vehicle shop';
        $('#shopSub').textContent = d.type === 'managed' ? 'Dealership' : 'Showroom';
        $('#money').innerHTML = `<span>Cash <b>${money(d.money.cash)}</b></span><span>Bank <b>${money(d.money.bank)}</b></span>`;
        renderFilters();
        renderList();
        renderDetail();
    }

    $('#cats').addEventListener('click', (e) => {
        const b = e.target.closest('button[data-cat]');
        if (!b) return;
        S.cat = b.dataset.cat;
        renderFilters();
        renderList();
    });
    $('#make').addEventListener('change', (e) => { S.make = e.target.value; renderList(); });
    $('#search').addEventListener('input', (e) => { S.search = e.target.value; renderList(); });
    $('#list').addEventListener('click', (e) => {
        const b = e.target.closest('button[data-model]');
        if (!b) return;
        S.selected = b.dataset.model;
        renderList();
        renderDetail();
    });
    $('#detail').addEventListener('input', updateCalc);
    $('#detail').addEventListener('change', (e) => { if (e.target.id === 'customer') S.customer = e.target.value; updateCalc(); });
    $('#detail').addEventListener('click', async (e) => {
        const b = e.target.closest('button[data-act]');
        if (!b || b.disabled) return;
        const shop = S.data.shop, model = S.selected, act = b.dataset.act;
        const terms = () => ({ down: Number($('#down').value), payments: Number($('#payments').value) });
        const customer = () => ($('#customer') ? $('#customer').value : '');
        b.disabled = true;
        try {
            if (act === 'buy') done(await post('buy', { shop, model }), 'Purchased!');
            else if (act === 'finance') done(await post('finance', { shop, model, ...terms() }), 'Financed!');
            else if (act === 'testdrive') done(await post('testDrive', { shop, model }));
            else if (act === 'display') {
                if (done(await post('display', { shop, model }), 'Display updated')) { S.data.display = model; renderList(); }
            } else if (act === 'offer-sale') done(await post('offer', { shop, kind: 'sale', model, customer: customer() }), 'Offer sent');
            else if (act === 'offer-testdrive') done(await post('offer', { shop, kind: 'testdrive', model, customer: customer() }), 'Offer sent');
            else if (act === 'offer-finance') done(await post('offer', { shop, kind: 'finance', model, customer: customer(), ...terms() }), 'Offer sent');
            else if (act === 'refresh') {
                const r = await post('customers', { shop });
                S.data.customers = (r && r.customers) || [];
                renderDetail();
            } else if (act === 'duty') {
                const r = await post('duty', { shop });
                if (done(r)) { S.data.onduty = r.onduty; S.data.dealer = r.onduty; renderDetail(); }
            }
        } finally {
            b.disabled = false;
        }
    });

    // ══ Offers ═══════════════════════════════════════════════════════════
    let offerTimer;
    function renderOffer(o) {
        const rows = [];
        if (o.plate) rows.push(['Plate', esc(o.plate)]);
        if (o.kind === 'finance' && o.terms) {
            rows.push(['Price', money(o.price)], ['Down payment (now)', money(o.terms.down)], ['Payments', `${esc(o.terms.paymentsleft)} × ${money(o.terms.paymentamount)}`]);
        } else if (o.kind !== 'testdrive') {
            rows.push(['Price', o.price > 0 ? money(o.price) : 'Free (gift)']);
        }
        $('#offerBody').innerHTML = `<h2>${esc(KIND[o.kind] || 'Offer')}</h2>
            <p class="sub">From ${esc(o.from)}</p>
            <div class="terms"><div><span>Vehicle</span><b>${esc(o.brand)} ${esc(o.vehicle)}</b></div>
            ${rows.map(([k, v]) => `<div><span>${k}</span><b>${v}</b></div>`).join('')}</div>
            <div class="timer"><i id="offerBar" style="width:100%"></i></div>
            <div class="row"><button type="button" class="btn danger" data-answer="no">Decline</button>
            <button type="button" class="btn primary" data-answer="yes">Accept</button></div>`;
        let left = Number(o.seconds) || 60;
        const total = left;
        clearInterval(offerTimer);
        offerTimer = setInterval(() => {
            left -= 1;
            const bar = $('#offerBar');
            if (bar) bar.style.width = `${Math.max(0, (left / total) * 100)}%`;
            if (left <= 0) { clearInterval(offerTimer); post('answer', { accept: false }); }
        }, 1000);
    }
    $('#offerBody').addEventListener('click', async (e) => {
        const b = e.target.closest('button[data-answer]');
        if (!b) return;
        clearInterval(offerTimer);
        done(await post('answer', { accept: b.dataset.answer === 'yes' }), b.dataset.answer === 'yes' ? 'Accepted' : null);
    });

    // ══ Finance desk ═════════════════════════════════════════════════════
    const due = (m) => (m < 0 ? `<span class="pill red">${-m} min overdue</span>` : `<span class="pill">next in ${m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m} min`}</span>`);
    function renderFinance(d) {
        $('#financeBody').innerHTML = `<div class="loan__top"><div><h2>Financed vehicles</h2><p class="sub">Cash ${money(d.money.cash)} · Bank ${money(d.money.bank)}</p></div>
            <button type="button" class="btn small" data-close>Close</button></div>
            ${d.vehicles.length ? '' : '<div class="empty">Nothing financed.</div>'}
            ${d.vehicles.map((v) => `<div class="loan">
                <div class="loan__top"><div><strong>${esc(v.name)}</strong><br><small>${esc(v.plate)}</small></div>${due(v.due)}</div>
                <div class="stats"><div><small>Balance</small><b>${money(v.balance)}</b></div><div><small>Payment</small><b>${money(v.payment)}</b></div><div><small>Payments left</small><b>${esc(v.left)}</b></div></div>
                <div class="row"><label class="field"><span>Amount</span><input type="number" min="${Math.min(v.payment, v.balance)}" max="${v.balance}" step="1" value="${Math.min(v.payment, v.balance)}" data-amount="${esc(v.plate)}"></label></div>
                <div class="row"><button type="button" class="btn primary" data-pay="${esc(v.plate)}">Make a payment</button><button type="button" class="btn" data-payoff="${esc(v.plate)}">Pay off ${money(v.balance)}</button></div>
            </div>`).join('')}`;
    }
    $('#financeBody').addEventListener('click', async (e) => {
        const pay = e.target.closest('button[data-pay]'), off = e.target.closest('button[data-payoff]');
        if (!pay && !off) return;
        const plate = (pay || off).dataset.pay || (pay || off).dataset.payoff;
        let res;
        if (pay) {
            const input = [...document.querySelectorAll('input[data-amount]')].find((i) => i.dataset.amount === plate);
            res = await post('pay', { plate, amount: Number(input && input.value) });
        } else {
            res = await post('payoff', { plate });
        }
        if (done(res, res && res.balance === 0 ? 'Paid off!' : 'Payment made')) {
            const fresh = await post('financed');
            if (fresh && !fresh.error) renderFinance(fresh);
        }
    });

    // ══ Test drive timer ════════════════════════════════════════════════
    let tdTimer;
    function startTimer(seconds) {
        let left = Number(seconds) || 0;
        const show = () => {
            $('#tdTime').textContent = `${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}`;
            $('#td').classList.toggle('is-low', left <= 10);
        };
        $('#td').classList.remove('is-hidden');
        show();
        clearInterval(tdTimer);
        tdTimer = setInterval(() => {
            left = Math.max(0, left - 1);
            show();
            if (left === 0) clearInterval(tdTimer);
        }, 1000);
    }

    // ══ Messages ═════════════════════════════════════════════════════════
    function hideAll() {
        ['#shop', '#offer', '#finance'].forEach((s) => $(s).classList.add('is-hidden'));
        clearInterval(offerTimer);
    }
    document.addEventListener('click', (e) => { if (e.target.closest('[data-close]')) close(); });
    window.addEventListener('message', (e) => {
        const d = e.data || {};
        if (d.action === 'open') {
            hideAll();
            if (d.screen === 'shop') {
                Object.assign(S, { data: d.data, cat: 'all', make: '', search: '', customer: '' });
                S.selected = d.data.display || (d.data.vehicles[0] && d.data.vehicles[0].model) || null;
                $('#search').value = '';
                renderShop();
                $('#shop').classList.remove('is-hidden');
            } else if (d.screen === 'offer') {
                renderOffer(d.data);
                $('#offer').classList.remove('is-hidden');
            } else if (d.screen === 'finance') {
                renderFinance(d.data);
                $('#finance').classList.remove('is-hidden');
            }
        } else if (d.action === 'close') {
            hideAll();
        } else if (d.action === 'testdrive') {
            startTimer(d.seconds);
        } else if (d.action === 'testdriveEnd') {
            clearInterval(tdTimer);
            $('#td').classList.add('is-hidden');
        }
    });
    window.addEventListener('keydown', (e) => {
        if (e.key !== 'Escape') return;
        if (!$('#offer').classList.contains('is-hidden')) { clearInterval(offerTimer); post('answer', { accept: false }); return; }
        if (!$('#shop').classList.contains('is-hidden') || !$('#finance').classList.contains('is-hidden')) close();
    });

    if (IN_GAME) {
        fetch(`https://${GetParentResourceName()}/vantaAccent`, { method: 'POST', body: '{}' })
            .then((r) => r.json())
            .then((d) => { if (d && /^#[0-9a-f]{3,8}$/i.test(d.accent || '')) document.documentElement.style.setProperty('--v-accent', d.accent); })
            .catch(() => {});
    }

    // ══ browser preview: sample data (?dealer, ?offer, ?finance, ?testdrive) ══
    if (!IN_GAME) {
        document.body.style.background = 'linear-gradient(180deg, #374151, #111827)';
        const dealer = location.search === '?dealer';
        const vehicles = [
            { model: 'adder', name: 'Adder', brand: 'Truffade', price: 280000, category: 'super' },
            { model: 'zentorno', name: 'Zentorno', brand: 'Pegassi', price: 725000, category: 'super' },
            { model: 'sultan', name: 'Sultan', brand: 'Karin', price: 12000, category: 'sports' },
            { model: 'coquette', name: 'Coquette', brand: 'Invetero', price: 65000, category: 'sports' },
            { model: 'blista', name: 'Blista', brand: 'Dinka', price: 13000, category: 'compacts' },
            { model: 'bati', name: 'Bati 801', brand: 'Pegassi', price: 24000, category: 'motorcycles' },
            { model: 'schafter2', name: 'Schafter', brand: 'Benefactor', price: 45000, category: 'sedans' },
            { model: 'vigero', name: 'Vigero', brand: 'Declasse', price: 39500, category: 'muscle' },
        ];
        const catalog = {
            shop: dealer ? 'luxury' : 'pdm', label: dealer ? 'Luxury Vehicle Shop' : 'Premium Deluxe Motorsport', type: dealer ? 'managed' : 'free-use',
            staff: dealer, dealer, onduty: dealer, vehicles, display: 'coquette', testDriveMinutes: 0.5,
            finance: { minDown: 10, maxPayments: 24, intervalHours: 24 },
            customers: dealer ? [{ id: 7, name: 'Sam <b>Cruz</b>' }, { id: 12, name: 'Alex Moreno' }] : [],
            money: { cash: 18450, bank: 92300 },
            options: { filterByMake: true, sortByName: true, hideOneCategory: true },
        };
        const financed = {
            vehicles: [
                { plate: '4KD821LP', name: 'Coquette', balance: 52650, payment: 4388, left: 12, due: 312 },
                { plate: '9XA112QE', name: 'Sultan', balance: 3240, payment: 1080, left: 3, due: -4 },
            ],
            warning: 10, clock: 'playtime', money: { cash: 18450, bank: 92300 },
        };
        window.ShopPreview = (event, data) => {
            if (event === 'close') { window.postMessage({ action: 'close' }, '*'); return {}; }
            if (event === 'buy' && data.model === 'zentorno') return { error: 'notenoughmoney', message: 'Not enough money' };
            if (event === 'finance' && data.down < Math.ceil((vehicles.find((v) => v.model === data.model) || { price: 0 }).price / 10)) return { error: 'downtoosmall', message: 'Down payment too small' };
            if (event === 'customers') return { customers: catalog.customers };
            if (event === 'duty') { catalog.onduty = !catalog.onduty; return { ok: true, onduty: catalog.onduty }; }
            if (event === 'financed') return financed;
            if (event === 'testDrive') { setTimeout(() => window.postMessage({ action: 'testdrive', seconds: 30 }, '*'), 0); return { ok: true }; }
            return { ok: true, balance: 100 };
        };
        const q = location.search;
        if (q === '?offer') {
            window.postMessage({ action: 'open', screen: 'offer', data: { kind: 'finance', vehicle: 'Coquette', brand: 'Invetero', price: 65000, terms: { down: 6500, paymentsleft: 12, paymentamount: 4875 }, from: 'Jordan <i>Vale</i>', seconds: 60 } }, '*');
        } else if (q === '?finance') {
            window.postMessage({ action: 'open', screen: 'finance', data: financed }, '*');
        } else if (q === '?testdrive') {
            window.postMessage({ action: 'testdrive', seconds: 30 }, '*');
        } else {
            window.postMessage({ action: 'open', screen: 'shop', data: catalog }, '*');
        }
    }
})();
