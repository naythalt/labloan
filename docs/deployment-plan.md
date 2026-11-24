# Rencana Deployment & Panduan Setup – Track B (EC2 + Docker + ECR)

Lingkungan: **AWS Academy Lab Project – Microservices and CI/CD Pipeline Builder** · Region **us-east-1** · Estimasi waktu ±1 jam

Langkah yang ditandai **📸** perlu di-screenshot sebagai bukti. Simpan screenshot di folder `evidence/` dengan nomor urut (`01-lab-credit.png`, dst.).

> ⚠️ Di halaman lab, **jangan klik "Reset"** karena semua resource akan terhapus. Selesai kerja, klik **End Lab**.

---

## 0. Nyalakan lab

1. Canvas → course **Lab Project** → **Modules → Lab Instructions**.
2. Klik **Start Lab**, tunggu lampu **AWS** hijau, lalu klik **AWS** untuk membuka console.
3. Pastikan region **N. Virginia (us-east-1)**.

📸 `01-lab-credit.png`: halaman lab dengan lampu hijau dan "Used $… of $40".

---

## 1. Buat repository ECR

1. Search **ECR** → **Create repository**.
2. Repository name: `loan-service` (visibility **Private**). Setting lain biarkan default.
3. **Create**.

📸 `02-ecr-repo.png`: repository `loan-service` muncul di daftar.

---

## 2. Buat environment Cloud9 (EC2 + Docker)

1. Search **Cloud9** → **Create environment**.
2. Isi:
   - Name: `labloan-dev`
   - Environment type: **New EC2 instance**
   - Instance type: **t3.small** (atau pilihan terkecil yang tersedia)
   - Platform: **Amazon Linux 2023** (atau Amazon Linux 2)
   - Timeout: **30 minutes**
   - Network settings → Connection: **Secure Shell (SSH)**
3. **Create**, tunggu 2–3 menit, lalu klik **Open**.
4. Di terminal Cloud9 (bagian bawah layar), jalankan:

```bash
docker --version
aws sts get-caller-identity
```

📸 `03-cloud9-docker.png`: IDE Cloud9 dengan output kedua perintah di atas.

---

## 3. Masukkan kode ke Cloud9

1. Di Cloud9: **File → Upload Local Files…** → pilih `labloan.zip`.
2. Di terminal:

```bash
unzip labloan.zip
cd labloan
chmod +x scripts/*.sh tests/*.sh
```

---

## 4. Build image & push ke ECR

```bash
./scripts/build_push_ecr.sh v1
```

Skrip ini login Docker ke ECR, build image dari `services/loan-service/Dockerfile`, memberi tag `v1`, push ke ECR, lalu menampilkan daftar image di ECR.

📸 `04-build-push.png`: output terminal sampai tabel image muncul.
📸 `05-ecr-image.png`: console ECR → repo `loan-service` → image dengan tag `v1`.

---

## 5. Jalankan container dari image ECR

```bash
./scripts/run_container.sh v1
```

Hasil yang diharapkan: `docker ps` menampilkan container `loan-service` dengan status **Up**, dan baris terakhir `{"service":"loan-service","status":"ok"}`.

📸 `06-docker-run.png`: output tersebut.

---

## 6. Uji 4 endpoint CRUD (dari dalam EC2)

```bash
./tests/test_api.sh | tee evidence/test-output-local.txt
```

| Langkah | Kode HTTP yang benar |
| --- | --- |
| GET /health | 200 |
| POST /loans | 201 |
| GET /loans/{id} | 200 |
| PUT /loans/{id} | 200, status jadi `RETURNED` |
| DELETE /loans/{id} | 204 |
| GET setelah dihapus | 404 |
| POST data tidak lengkap | 400 |

📸 `07-curl-test.png`: output terminal lengkap.

---

## 7. Buka akses dari luar (laptop kamu)

1. Console → **EC2 → Instances** → pilih instance bernama `aws-cloud9-labloan-dev-…`.
2. Catat **Public IPv4 address**.
3. Tab **Security** → klik nama security group → **Edit inbound rules → Add rule**:
   - Type: **Custom TCP** · Port: **8080** · Source: **My IP**
   - **Save rules**

📸 `08-security-group.png`: inbound rule port 8080 dengan source IP kamu.

4. Dari laptop, buka browser ke `http://<Public-IP>:8080/health`, atau jalankan dari terminal laptop (Git Bash/WSL):

```bash
./tests/test_api.sh http://<Public-IP>:8080
```

📸 `09-public-test.png`: browser atau terminal laptop yang menampilkan respons dari EC2.

> Public IP Cloud9 bisa berubah setelah hibernasi atau End Lab. Kalau tidak bisa diakses, cek ulang IP-nya dan pastikan container masih jalan (`docker ps`; kalau mati, jalankan `./scripts/run_container.sh v1`).

---

## 8. Selesai kerja

- Klik **End Lab** di halaman lab. Instance berhenti otomatis, dan Cloud9 juga hibernasi setelah 30 menit idle.
- Setelah tugas **selesai dinilai**: jalankan `./scripts/cleanup.sh` (hapus container dan repo ECR), lalu hapus environment Cloud9 dari console Cloud9.

---

## Checklist bukti AWS

- [ ] 01 Lab aktif + kredit
- [ ] 02 Repository ECR
- [ ] 03 Cloud9 + `docker --version`
- [ ] 04 Output build & push
- [ ] 05 Image `v1` di ECR
- [ ] 06 `docker ps` + health OK
- [ ] 07 Output curl 4 endpoint
- [ ] 08 Security group port 8080
- [ ] 09 Akses dari laptop
