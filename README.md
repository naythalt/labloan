# LabLoan - Sistem Peminjaman Alat Lab (Microservices di AWS)

Proyek individu Cloud Computing - **Track B: Containers (EC2 + Docker + ECR)**
Nayla Thalita - 24/535820/TK/59467

LabLoan adalah REST API untuk mengelola katalog alat laboratorium dan mencatat peminjamannya.
Aplikasi terdiri dari **dua microservice** yang masing-masing dikemas sebagai Docker image,
disimpan di **Amazon ECR**, dan dijalankan sebagai container di **satu instance Amazon EC2**
(instance milik environment Cloud9) di AWS Academy Learner Lab, region `us-east-1`.

## 1. Arsitektur (as-built)

![Arsitektur as-built](docs/architecture.png)

Alur request:

1. Pengguna memanggil API dari laptop lewat IP publik EC2: port `8080` (loan-service) dan `8081` (item-service).
   Security group hanya membuka kedua port itu untuk IP pengguna (`/32`).
2. Saat peminjaman baru dibuat (`POST /loans`), **loan-service memanggil item-service**
   (`GET http://item-service:8081/items/{itemId}`) lewat Docker network `labloan-net` untuk memastikan
   alat ada, kondisinya `GOOD`, dan stoknya masih cukup.
3. Masing-masing service menyimpan data di SQLite pada **Docker volume** sendiri (`loan-data`, `item-data`),
   sehingga data tidak hilang walau container dihapus atau EC2 di-restart.
4. Image diambil dari **ECR** (repo private `loan-service` dan `item-service`, tag berversi).
5. Log tiap request ditulis dalam format JSON ke stdout dan dibaca dengan `docker logs`. Docker HEALTHCHECK
   menandai container `healthy`/`unhealthy`, dan metrik EC2 (CPU, network) terlihat di CloudWatch.

### Layanan AWS yang dipakai

| Layanan | Nama resource | Peran |
| --- | --- | --- |
| Amazon EC2 (lewat Cloud9) | environment `labloan-dev`, t3.small, Amazon Linux | Host Docker untuk kedua container |
| Amazon ECR | repo private `loan-service` (tag `v1`, `v2`) dan `item-service` (tag `v1`) | Menyimpan image Docker, scan on push aktif |
| VPC + Security group | default VPC, SG instance Cloud9 | Inbound TCP 8080 dan 8081 hanya dari IP pribadi |
| IAM | role `voclabs` (kredensial sementara Cloud9) | Izin push/pull ECR, tanpa access key di kode |
| Amazon CloudWatch | metrik bawaan EC2 | Pemantauan CPU dan network instance |

### Keputusan desain dan trade-off

| Keputusan | Alasan | Trade-off |
| --- | --- | --- |
| Dua container di **satu EC2** (bukan ECS/ALB) | Hemat kredit lab ($40), setup sederhana, cukup untuk syarat Track B | Satu titik kegagalan; tidak ada auto scaling. Untuk produksi, pindah ke ECS + ALB |
| **SQLite di Docker volume** (bukan RDS/DynamoDB) | DynamoDB diblokir di lab; RDS menambah biaya | Tidak bisa dipakai bersama banyak instance; backup manual |
| Integrasi **HTTP sinkron** loan -> item | Sederhana dan mudah diuji | Kalau item-service mati, peminjaman baru tidak bisa dibuat (dibalas 503, bukan crash). Data lama tetap bisa dibaca |
| Stok dihitung di loan-service (`totalQuantity` dikurangi peminjaman `BORROWED`) | Tidak perlu transaksi lintas service | Dua request bersamaan untuk unit terakhir bisa lolos bersamaan (race condition kecil, diterima untuk skala lab) |
| Akses langsung ke IP publik EC2 (HTTP) | Tanpa biaya load balancer / domain | Tidak ada HTTPS; IP berubah setiap lab dinyalakan ulang |

## 2. Service dan API

| Service | Port | Image ECR | Fungsi |
| --- | --- | --- | --- |
| `item-service` | 8081 | `item-service:v1` | CRUD katalog alat lab |
| `loan-service` | 8080 | `loan-service:v2` | CRUD peminjaman, memanggil item-service |

### item-service (`http://<IP>:8081`)

| Method | Path | Fungsi | Respons |
| --- | --- | --- | --- |
| `GET` | `/health` | Cek service hidup | `200` |
| `POST` | `/items` | Tambah alat | `201`, `400` input salah, `409` inventoryCode dobel |
| `GET` | `/items` | Daftar semua alat | `200` |
| `GET` | `/items/{itemId}` | Detail alat | `200` / `404` |
| `PUT` | `/items/{itemId}` | Ubah alat (sebagian field boleh) | `200` / `400` / `404` |
| `DELETE` | `/items/{itemId}` | Hapus alat | `204` / `404` |

Entitas `Item`: `itemId` (UUID), `name`, `inventoryCode` (unik), `location`,
`condition` (`GOOD` / `NEEDS_REPAIR` / `BROKEN`, default `GOOD`), `totalQuantity` (bilangan bulat >= 0),
`createdAt`, `updatedAt`.

### loan-service (`http://<IP>:8080`)

| Method | Path | Fungsi | Respons |
| --- | --- | --- | --- |
| `GET` | `/health` | Cek service hidup + status koneksi ke item-service | `200` |
| `POST` | `/loans` | Catat peminjaman (cek alat ke item-service) | `201`, `400` input/itemId salah, `409` alat rusak/stok habis, `503` item-service mati |
| `GET` | `/loans` | Daftar peminjaman, filter opsional `?status=BORROWED` dan `?itemId=` | `200` |
| `GET` | `/loans/{loanId}` | Detail peminjaman | `200` / `404` |
| `PUT` | `/loans/{loanId}` | Ubah data, mis. `{"status":"RETURNED"}` | `200` / `400` / `404` / `409` / `503` |
| `DELETE` | `/loans/{loanId}` | Hapus catatan | `204` / `404` |

Entitas `Loan`: `loanId` (UUID), `itemId`, `itemName` (diambil dari item-service), `borrowerName`,
`borrowerNim`, `loanDate` dan `dueDate` (`YYYY-MM-DD`), `status` (`BORROWED` / `RETURNED`),
`createdAt`, `updatedAt`. Data peminjaman dari versi `v1` (sebelum ada item-service) tetap terbaca;
kolom `itemId`-nya bernilai `null`.

Semua error dibalas dengan JSON `{"message": "..."}`.

### Contoh

```bash
# tambah alat
curl -X POST http://<IP>:8081/items -H 'Content-Type: application/json' \
  -d '{"name":"Osiloskop Rigol DS1054Z","inventoryCode":"OSC-01","location":"Lab Elektronika Dasar","totalQuantity":2}'

# pinjam alat (pakai itemId dari respons di atas)
curl -X POST http://<IP>:8080/loans -H 'Content-Type: application/json' \
  -d '{"itemId":"<itemId>","borrowerName":"Nayla Thalita","borrowerNim":"24/535820/TK/59467","loanDate":"2026-12-02","dueDate":"2026-12-05"}'

# kembalikan
curl -X PUT http://<IP>:8080/loans/<loanId> -H 'Content-Type: application/json' -d '{"status":"RETURNED"}'
```

## 3. Keamanan

- **Security group**: inbound hanya TCP 8080 dan 8081 dari IP pribadi (`My IP`, `/32`). Tidak ada `0.0.0.0/0` untuk port aplikasi.
- **IAM**: push/pull ECR memakai kredensial sementara role `voclabs` yang disediakan Cloud9. Tidak ada access key di kode,
  di image, atau di Git. `.gitignore` menolak `.env` dan `.aws/`. Cek dengan `./scripts/check_secrets.sh`.
- **Container**: berjalan sebagai user biasa (`uid 10001`), bukan root. ECR **scan on push** aktif untuk mendeteksi celah keamanan di image.
- **ECR private**: image tidak bisa ditarik publik.
- **Validasi input** di kedua service (field wajib, format tanggal, enum status/kondisi, angka stok).

## 4. Observability

- Setiap request dicatat sebagai satu baris JSON (`time`, `service`, `method`, `path`, `status`, `durationMs`)
  plus event penting (`loan_created`, `item_service_unreachable`, dll.). Lihat dengan
  `docker logs -f loan-service` atau simpan sebagai bukti dengan `./scripts/collect_logs.sh`.
- `GET /health` di loan-service melaporkan status item-service (`ok` / `unreachable`).
- Docker `HEALTHCHECK` tiap 30 detik; status terlihat di `docker ps` (`healthy`).
- CloudWatch: tab **Monitoring** instance EC2 menampilkan CPU utilization dan network.

## 5. Pengujian

| Skrip | Dijalankan di | Yang diuji |
| --- | --- | --- |
| `tests/test_api.sh [loan_url] [item_url]` | laptop atau Cloud9 | 20 cek: CRUD item, CRUD loan, integrasi (stok habis 409, itemId salah 400), validasi 400, hapus 204/404 |
| `tests/test_persistence.sh` | Cloud9 | Buat data, hapus kedua container, jalankan ulang dari ECR, data masih ada |
| `tests/test_persistence.sh create` lalu `check` | Cloud9 | Data tetap ada setelah End Lab lalu Start Lab (EC2 berhenti dan menyala lagi) |
| `tests/test_failure.sh` | Cloud9 | Skenario 1: item-service mati -> loan-service membalas 503 dan tetap melayani GET, lalu pulih. Skenario 2: proses loan-service crash -> Docker me-restart otomatis, data utuh |

Semua skrip mencetak `[PASS]`/`[FAIL]` dan ringkasan di akhir. Output dan screenshot ada di folder [`evidence/`](evidence/).

## 6. Deployment

Langkah lengkap (dengan screenshot yang perlu diambil) ada di [`docs/deployment-plan.md`](docs/deployment-plan.md). Ringkasnya, di terminal Cloud9:

```bash
git clone https://github.com/naythalt/labloan.git && cd labloan
./scripts/build_push_ecr.sh item-service v1     # build + push ke ECR
./scripts/build_push_ecr.sh loan-service v2
./scripts/run_container.sh v2 v1                # pull dari ECR + jalankan kedua container
```

Lalu buka port 8080 dan 8081 di security group untuk `My IP`, dan uji dari laptop:

```bash
./tests/test_api.sh http://<IP-publik>:8080 http://<IP-publik>:8081
```

Menjalankan di komputer sendiri (tanpa AWS): `docker compose up -d --build`, lalu `./tests/test_api.sh`.

## 7. Cleanup

Setelah nilai keluar:

1. Di Cloud9: `./scripts/cleanup.sh` (menghapus container, network, volume, dan kedua repo ECR).
2. Hapus environment Cloud9 `labloan-dev` dari console Cloud9 (instance EC2 ikut terhapus).
3. Hapus inbound rule 8080/8081 kalau security group masih ada.
4. Klik **End Lab**.

Resource bawaan lab (`MonolithicAppServer`, `MicroservicesIDE`, `ECSTasksEnforcer`) tidak disentuh.
Selama masa penilaian, cukup klik **End Lab** setiap selesai kerja: instance EC2 berhenti sehingga tidak memakai kredit.

## 8. Struktur repo

```
.
├── services/
│   ├── loan-service/        # app.py (Flask), Dockerfile, requirements.txt
│   └── item-service/        # app.py (Flask), Dockerfile, requirements.txt
├── scripts/
│   ├── build_push_ecr.sh    # build image + push ke ECR (per service, per tag)
│   ├── run_container.sh     # pull dari ECR + jalankan kedua container
│   ├── collect_logs.sh      # simpan docker logs sebagai bukti
│   ├── check_secrets.sh     # pastikan tidak ada kredensial di Git
│   └── cleanup.sh           # hapus resource setelah selesai
├── tests/
│   ├── test_api.sh          # uji API + integrasi
│   ├── test_persistence.sh  # uji data tetap ada setelah restart
│   └── test_failure.sh      # skenario failure & recovery
├── docker-compose.yml       # menjalankan kedua service secara lokal
├── docs/
│   ├── architecture.png     # diagram as-built
│   ├── diagram.py           # pembuat diagram (matplotlib)
│   └── deployment-plan.md   # langkah deploy + daftar screenshot bukti
└── evidence/                # screenshot & output tes
```

## 9. Riwayat versi

| Versi | Minggu | Perubahan |
| --- | --- | --- |
| `loan-service:v1` | 12 | CRUD peminjaman, SQLite di volume, deploy ke EC2 dari ECR |
| `item-service:v1`, `loan-service:v2` | 14 | Service kedua (katalog alat), integrasi cek stok, `GET /loans`, log JSON, healthcheck, user non-root, scan ECR, tes persistensi dan failure/recovery |
