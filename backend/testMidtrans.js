require('dotenv').config();
const midtransClient = require('midtrans-client');

const key = (process.env.MIDTRANS_SERVER_KEY || '').trim();
console.log('Server key terbaca?', key ? 'ya' : 'TIDAK');
console.log('Awalan:', key.slice(0, 14)); // seharusnya: SB-Mid-server-
console.log('Panjang:', key.length);

const snap = new midtransClient.Snap({ isProduction: false, serverKey: key });

snap
  .createTransaction({
    transaction_details: { order_id: 'TES-' + Date.now(), gross_amount: 10000 },
  })
  .then((r) => console.log('BERHASIL:', r.redirect_url))
  .catch((e) => console.log('GAGAL:', e.message));