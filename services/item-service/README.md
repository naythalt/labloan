# item-service

Service kedua LabLoan: katalog alat lab (nama, kode inventaris, lokasi, kondisi, jumlah unit).

- Port: 8081, image ECR `item-service:v1`
- Data: SQLite `/data/items.db` di Docker volume `item-data`
- Endpoint: `GET /health`, `POST /items`, `GET /items`, `GET /items/{itemId}`, `PUT /items/{itemId}`, `DELETE /items/{itemId}`
- Dipanggil oleh loan-service (`GET /items/{itemId}`) untuk mengecek alat dan stok sebelum peminjaman dicatat.

Daftar API lengkap ada di README utama.
