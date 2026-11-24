# LabLoan – Sistem Peminjaman Alat Lab (Microservices di AWS)

Proyek individu Cloud Computing · **Track B – Containers (EC2 + Docker + ECR)**
Nayla Thalita · 24/535820/TK/59467

REST API untuk mencatat peminjaman alat laboratorium. Setiap service dikemas sebagai Docker image,
disimpan di **Amazon ECR**, dan dijalankan sebagai container di **Amazon EC2** (instance Cloud9),
di lingkungan AWS Academy Lab Project (region `us-east-1`).

![Arsitektur](docs/architecture.png)

## Service

| Service | Status | Port | Fungsi |
| --- | --- | --- | --- |
| `loan-service` | ✅ dibangun (week 12) | 8080 | CRUD data peminjaman, SQLite di volume `loan-data` |
| `item-service` | 📝 direncanakan | 8081 | Katalog alat lab (lihat `services/item-service/README.md`) |

## Komponen AWS

| Komponen | Nama resource | Peran |
| --- | --- | --- |
| Amazon EC2 (via Cloud9) | `labloan-dev` (t3.small) | Host Docker untuk semua container |
| Amazon ECR | repo `loan-service` (private) | Menyimpan image Docker, tag `v1` |
| Security group | SG instance Cloud9 | Inbound TCP 8080 hanya dari IP pribadi |
| IAM | role `voclabs` (kredensial sementara Cloud9) | Izin push/pull ke ECR |

## Entitas: `Loan`

| Atribut | Tipe | Keterangan |
| --- | --- | --- |
| `loanId` | TEXT (UUID) | Primary key, dibuat server |
| `itemName` | TEXT | Nama alat |
| `borrowerName` | TEXT | Nama peminjam |
| `borrowerNim` | TEXT | NIM peminjam |
| `loanDate` | TEXT `YYYY-MM-DD` | Tanggal pinjam |
| `dueDate` | TEXT `YYYY-MM-DD` | Batas kembali |
| `status` | `BORROWED` \| `RETURNED` | Default `BORROWED` |
| `createdAt`, `updatedAt` | TEXT ISO 8601 | Dibuat server |

## Endpoint `loan-service`

| Method | Path | Fungsi | Sukses |
| --- | --- | --- | --- |
| `GET` | `/health` | Cek service hidup | `200` |
| `POST` | `/loans` | Catat peminjaman baru | `201` |
| `GET` | `/loans/{loanId}` | Lihat detail peminjaman | `200` / `404` |
| `PUT` | `/loans/{loanId}` | Ubah data, mis. `{"status":"RETURNED"}` | `200` / `404` |
| `DELETE` | `/loans/{loanId}` | Hapus catatan | `204` / `404` |

Input tidak valid → `400` dengan `{"message": "..."}`.

## Jalankan lokal (opsional, butuh Docker)

```bash
docker build -t loan-service services/loan-service
docker run -d -p 8080:8080 -v loan-data:/data --name loan-service loan-service
./tests/test_api.sh http://localhost:8080
```

## Struktur repo

```
.
├── services/
│   ├── loan-service/        # app.py (Flask), Dockerfile, requirements.txt
│   └── item-service/        # rencana service kedua
├── scripts/
│   ├── build_push_ecr.sh    # build image + push ke ECR
│   ├── run_container.sh     # pull dari ECR + jalankan container
│   └── cleanup.sh           # hapus resource setelah selesai
├── tests/test_api.sh        # uji 4 endpoint dengan curl
├── docs/
│   ├── architecture.png     # diagram arsitektur
│   └── deployment-plan.md   # langkah setup + checklist bukti
└── evidence/                # screenshot & output tes
```

## Deployment

Langkah lengkap ada di [`docs/deployment-plan.md`](docs/deployment-plan.md). Ringkasnya:

1. Buat repo ECR `loan-service` dan environment Cloud9 `labloan-dev`.
2. `./scripts/build_push_ecr.sh v1` untuk build dan push image ke ECR.
3. `./scripts/run_container.sh v1` untuk pull dan menjalankan container di port 8080.
4. Buka port 8080 di security group untuk *My IP*, lalu `./tests/test_api.sh http://<IP>:8080`.

## Status (Week 12)

- [x] Desain arsitektur, 2 service direncanakan, entitas & endpoint
- [x] `loan-service` + Dockerfile
- [ ] Image di-push ke ECR dan diuji di EC2 (lihat `evidence/`)
- [ ] `item-service` (minggu berikutnya)
