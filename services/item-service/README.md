# item-service (direncanakan)

Service kedua LabLoan, dibangun setelah week 12.

- **Fungsi:** katalog alat lab (nama alat, kode inventaris, lokasi, kondisi, jumlah tersedia)
- **Port:** 8081
- **Endpoint rencana:** `GET /items`, `GET /items/{itemId}`, `POST /items`, `PUT /items/{itemId}`
- **Hubungan dengan loan-service:** loan-service akan memanggil `GET /items/{itemId}` untuk memastikan alat tersedia sebelum peminjaman dicatat
- **Deploy:** image Docker terpisah di ECR repo `item-service`, berjalan sebagai container kedua di EC2 yang sama
