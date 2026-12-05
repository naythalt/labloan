# Panduan Deployment - Track B (EC2 + Docker + ECR), Week 14

Lingkungan: AWS Academy Lab Project - Microservices and CI/CD Pipeline Builder, region us-east-1.
Repo di laptop: `C:\Users\Nayla\KULIAH\CC\labloan` (di terminal UCRT64: `~/KULIAH/CC/labloan`).
Estimasi waktu: sekitar 1 jam.

Langkah yang ditandai **[Screenshot NN-nama.png]** perlu di-screenshot sebagai bukti dan disimpan di folder `evidence/`.
Screenshot 01-09 sudah diambil di week 12 (loan-service v1); week 14 melanjutkan dari nomor 10.

Catatan penting:

- Di halaman lab, **jangan klik Reset** karena semua resource akan terhapus. Selesai kerja, klik **End Lab**.
- Jangan menyentuh resource bawaan lab: `MonolithicAppServer`, `MicroservicesIDE`, `ECSTasksEnforcer`.

---

## 0. Nyalakan lab dan buka Cloud9

1. Canvas -> course Lab Project -> Modules -> Lab Instructions -> **Start Lab**. Tunggu lampu AWS hijau, klik **AWS**.
2. Pastikan region **N. Virginia (us-east-1)**.
3. Search **Cloud9** -> environment `labloan-dev` -> **Open**. Tunggu terminal di bawah muncul.

## 1. Ambil kode terbaru dari GitHub

Folder `labloan` lama (dari zip week 12) disimpan dulu dengan nama lain, lalu repo di-clone ulang.
Data lama **tidak hilang** karena tersimpan di Docker volume, bukan di folder ini.

```bash
cd ~/environment
mv labloan labloan-week12
git clone https://github.com/naythalt/labloan.git
cd labloan
chmod +x scripts/*.sh tests/*.sh
```

## 2. Build dan push kedua image ke ECR

```bash
./scripts/build_push_ecr.sh item-service v1
./scripts/build_push_ecr.sh loan-service v2
```

Skrip membuat repo ECR `item-service` kalau belum ada, menyalakan *scan on push*, login, build, push,
lalu menampilkan tabel image di ECR.

**[Screenshot 10-build-push-v2.png]** output terminal sampai tabel image `loan-service` (ada `v1` dan `v2`).

Lalu buka console **ECR** -> Private repositories.

**[Screenshot 11-ecr-repos.png]** daftar repo: `loan-service` dan `item-service`.
**[Screenshot 12-ecr-scan.png]** klik repo `loan-service` -> image `v2` -> bagian *Vulnerabilities* / hasil scan.

## 3. Jalankan kedua container dari ECR

```bash
./scripts/run_container.sh v2 v1
```

Skrip ini menghentikan container lama, membuat network `labloan-net`, pull image dari ECR, lalu menjalankan
`item-service` dan `loan-service`. Container lama dari week 12 (loan-service v1) ikut dihapus otomatis;
datanya tetap ada di volume `loan-data`.

Port yang dibuka:
- `loan-service`: `0.0.0.0:8080`, jadi bisa diakses dari luar (dibatasi security group).
- `item-service`: `127.0.0.1:8081`, hanya bisa diakses dari dalam EC2. loan-service memanggilnya lewat network
  internal `labloan-net`. Jadi item-service **tidak terbuka ke internet**.

Hasil yang benar:

- tabel `docker ps` berisi 2 container dengan status `Up` (kolom PORTS item-service: `127.0.0.1:8081->8081/tcp`)
- `{"service":"item-service","status":"ok"}`
- `{"dependencies":{"item-service":"ok"},"service":"loan-service","status":"ok"}`

Tunggu 30 detik, lalu `docker ps -a` sekali lagi sampai statusnya `(healthy)`. Kalau masih ada container lain
dari week 12 (nama selain `item-service` dan `loan-service`), hapus dengan `docker rm -f <nama>`.

**[Screenshot 13-docker-run-v2.png]** output di atas.

## 4. Cek security group (hanya 8080 dari My IP)

1. Console -> **EC2 -> Instances** -> pilih `aws-cloud9-labloan-dev-...`. Catat **Public IPv4 address**.
2. Tab **Security** -> klik nama security group -> **Edit inbound rules**.
3. Rule 8080: pastikan Source **My IP** (kalau IP rumah/kampus berubah, pilih My IP lagi).
4. **Jangan** buat rule 8081. Kalau sudah ada rule 8081, klik **Delete**. **Save rules**.

**[Screenshot 14-security-group.png]** inbound rules: 8080 dari IP kamu (`/32`), tidak ada 8081, tidak ada `0.0.0.0/0`.

## 5. Uji API

### 5a. CRUD lengkap kedua service (di Cloud9)

item-service hanya bisa diakses dari dalam EC2, jadi tes lengkap dijalankan di terminal Cloud9:

```bash
./tests/test_api.sh | tee evidence/test-api-output.txt
```

Baris terakhir harus `HASIL: 20 PASS, 0 FAIL`.

**[Screenshot 15-test-api.png]** bagian akhir output (ringkasan PASS).

### 5b. Akses dari laptop lewat internet

Di laptop, buka terminal UCRT64 (MSYS2):

```bash
cd ~/KULIAH/CC/labloan
git checkout main && git pull
curl http://<Public-IP>:8080/health
curl http://<Public-IP>:8080/loans
```

Opsional: buka `http://<Public-IP>:8080/loans` di browser.

## 6. Uji persistensi data (di Cloud9)

### 6a. Container dihapus lalu dibuat ulang

```bash
./tests/test_persistence.sh | tee evidence/test-persistence-output.txt
```

Skrip membuat 1 alat + 1 peminjaman, menghapus kedua container (`docker rm -f`), menjalankan ulang dari ECR,
lalu mengecek datanya. Baris terakhir harus `HASIL: PASS, data tetap ada setelah restart`.
Perhatikan ID container sebelum dan sesudah berbeda.

**[Screenshot 16-persistence-container.png]**

### 6b. EC2 dimatikan lalu dinyalakan (lebih kuat, disarankan)

1. Di Cloud9: `./tests/test_persistence.sh create`
2. Klik **End Lab**, tunggu lampu merah. Lalu **Start Lab** lagi dan buka Cloud9 `labloan-dev`.
3. Di terminal Cloud9:

```bash
cd ~/environment/labloan
docker ps                                   # container harus sudah hidup lagi otomatis
./tests/test_persistence.sh check | tee evidence/test-persistence-after-endlab.txt
```

Kalau `docker ps` kosong, jalankan `./scripts/run_container.sh v3 v1` dulu.
Ingat: IP publik berubah setelah Start Lab, jadi cek IP baru dan perbarui Source di security group kalau perlu.

**[Screenshot 17-persistence-endlab.png]**

## 7. Skenario failure dan recovery (di Cloud9)

```bash
./tests/test_failure.sh | tee evidence/test-failure-output.txt
```

- Skenario 1: `item-service` dimatikan. `loan-service` tetap hidup, `GET /loans` tetap 200, `POST /loans` dibalas 503
  dengan pesan jelas, dan log mencatat `item_service_unreachable`. Setelah `item-service` dinyalakan lagi, `POST /loans` berhasil 201.
- Skenario 2: proses `loan-service` dibunuh. Docker menyalakannya lagi otomatis (`RestartCount` naik), data tetap ada.

Baris terakhir harus `HASIL: 5 PASS, 0 FAIL`.

**[Screenshot 18-failure-recovery.png]** (boleh 2 screenshot kalau tidak muat: `18a`, `18b`).

## 8. Bukti log dan monitoring

```bash
./scripts/collect_logs.sh
docker logs --tail 15 loan-service
```

**[Screenshot 19-docker-logs.png]** log JSON di terminal.

Console -> **EC2 -> Instances** -> instance Cloud9 -> tab **Monitoring**.

**[Screenshot 20-cloudwatch-ec2.png]** grafik CPU utilization dan network.

## 9. Uji keamanan

Skrip `tests/test_security.sh` punya 3 mode.

### 9a. Di Cloud9: port, security group, input berbahaya, secret

```bash
./tests/test_security.sh local | tee evidence/test-security-local.txt
```

Yang dicek:
- A. item-service hanya terbuka di `127.0.0.1:8081` (tidak bisa dari internet).
- B. Security group: 8080 hanya dari `/32`, tidak ada rule 8081, tidak ada `0.0.0.0/0`
  (kalau role lab tidak boleh membaca security group, bagian ini `SKIP` dan buktinya screenshot 14).
- C. 15 cek input berbahaya: SQL injection, tag `<script>`, path traversal `../health`, tipe data salah,
  JSON rusak, body terlalu besar (413), method salah (405). Semua harus dibalas 4xx, tidak ada 5xx,
  dan tabel data tetap utuh.
- D. Tidak ada kredensial (access key, secret key, password, private key) di file maupun riwayat Git.

Baris terakhir harus `HASIL: ... PASS, 0 FAIL`.

**[Screenshot 21-security-local.png]** (boleh 2 screenshot: `21a`, `21b`).

### 9b. Di laptop: 8080 bisa, 8081 tertutup dari internet

```bash
cd ~/KULIAH/CC/labloan
./tests/test_security.sh public <Public-IP> | tee evidence/test-security-public.txt
```

Harus `8080 -> 200` dan `8081 -> 000` (000 artinya tidak tersambung).

**[Screenshot 22-security-public.png]**

### 9c. Akses dari IP lain ditolak

Cloud9 punya IP publik sendiri yang **bukan** My IP, jadi bisa dipakai sebagai "orang lain":

```bash
./tests/test_security.sh other-ip | tee evidence/test-security-other-ip.txt
```

Harus `8080 -> 000` dan `8081 -> 000`.

**[Screenshot 23-security-other-ip.png]**

Bukti tambahan (opsional): matikan Wi-Fi HP, pakai data seluler, buka `http://<Public-IP>:8080/health`.
Halaman harus gagal dimuat (timeout). **[Screenshot 26-security-hp.png]**

Bukti scan image ada di screenshot 12.

## 10. Pindahkan file bukti ke laptop

File `.txt` yang dibuat di Cloud9 ada di folder `labloan/evidence/`. Di panel file Cloud9 (kiri),
klik kanan file -> **Download**, lalu simpan ke `C:\Users\Nayla\KULIAH\CC\labloan\evidence\`.
Simpan juga semua screenshot ke folder yang sama. Setelah itu, di UCRT64:

```bash
cd ~/KULIAH/CC/labloan
./scripts/check_secrets.sh
git add evidence
git commit -m "docs: bukti week 14 (deploy v2, tes API, persistensi, failure, keamanan, log)"
git push
```

## 10b. Halaman web (loan-service v3)

Di Cloud9:

```bash
cd ~/environment/labloan
git pull
./scripts/build_push_ecr.sh loan-service v3
./scripts/run_container.sh v3 v1
./tests/test_api.sh | tee evidence/test-api-output-v3.txt
./tests/test_security.sh local | tee evidence/test-security-local-v3.txt
```

Kedua tes harus `0 FAIL`. Kalau katalog di halaman web masih kosong, tambah 1-2 alat dulu:

```bash
curl -X POST http://localhost:8081/items -H 'Content-Type: application/json' \
  -d '{"name":"Osiloskop Rigol DS1054Z","inventoryCode":"OSC-001","location":"Lab Elektronika Dasar","totalQuantity":2}'
```

Lalu di laptop buka `http://<Public-IP>:8080/` di browser, coba pinjam 1 alat lalu klik **Kembalikan**.

**[Screenshot 24-web-ui.png]** halaman web dengan katalog dan daftar peminjaman.
**[Screenshot 25-v3-tests.png]** baris `HASIL` dari kedua tes di atas.

## 11. Video demo (3-5 menit)

Rekam layar (misalnya OBS atau Xbox Game Bar `Win + Alt + R`) saat lab masih menyala. Urutan yang disarankan:

1. (30 detik) Diagram arsitektur di README: 2 container di 1 EC2, ECR, volume, security group.
2. (60 detik) AWS Console: ECR (2 repo + hasil scan), EC2 instance, security group (hanya 8080 dari My IP), tab Monitoring.
3. (90 detik) Aplikasi berjalan: buka halaman web `http://<Public-IP>:8080/`, pinjam lalu kembalikan alat, lalu `docker ps` dan `./tests/test_api.sh`.
4. (45 detik) Uji keamanan singkat: `./tests/test_security.sh public <IP>` di laptop (8081 tertutup).
5. (45 detik) Failure/recovery: `docker stop item-service` -> `POST /loans` dibalas 503 -> `docker start item-service` -> 201.
6. (30 detik) Alasan desain dan trade-off (tabel di README): satu EC2 hemat kredit, SQLite karena DynamoDB diblokir, dll.

Unggah ke YouTube (Unlisted) atau Google Drive (akses "Anyone with the link"), lalu taruh link-nya di README.

## 12. Pengumpulan

- Tenggat: **10 Desember 2026, 23.59 WIB**.
- Nama file: `NIU_NamaLengkap_CC`, contoh `535820_NaylaThalita_CC.pdf` / `.zip`.
- Sebelum submit: repo GitHub di-set **Public** (Settings -> General -> Danger Zone -> Change visibility),
  link video bisa dibuka penilai, dan `./scripts/check_secrets.sh` hasilnya `OK` semua.
- Setelah semua bukti dan video selesai: jalankan cleanup (README bagian Cleanup) agar tidak ada resource berbayar.

## 13. Selesai kerja

- Klik **End Lab**. Instance EC2 berhenti sehingga tidak memakai kredit.
- Setelah nilai keluar: ikuti bagian **Cleanup** di README (`./scripts/cleanup.sh`, hapus environment Cloud9).

---

## Checklist bukti week 14

- [ ] 10 Output build & push v2
- [ ] 11 Dua repo ECR
- [ ] 12 Hasil scan image
- [ ] 13 `docker ps` 2 container healthy + health OK
- [ ] 14 Security group: hanya 8080 dari My IP, tidak ada 8081
- [ ] 15 Tes API (Cloud9): 20 PASS
- [ ] 16 Persistensi setelah container dibuat ulang
- [ ] 17 Persistensi setelah End Lab -> Start Lab
- [ ] 18 Failure & recovery: 5 PASS
- [ ] 19 Docker logs (JSON)
- [ ] 20 CloudWatch monitoring EC2
- [ ] 21 Uji keamanan lokal (port, SG, input berbahaya, secret): 0 FAIL
- [ ] 22 Uji keamanan dari laptop: 8080 bisa, 8081 tertutup
- [ ] 23 Uji keamanan dari IP lain: 8080 & 8081 ditolak
- [ ] 24 Halaman web loan-service v3
- [ ] 25 Tes API dan keamanan ulang di v3: 0 FAIL
- [ ] 26 (opsional) Akses dari HP data seluler gagal
- [ ] Video demo 3-5 menit, link di README
- [ ] Repo Public, file submit `NIU_NamaLengkap_CC`
