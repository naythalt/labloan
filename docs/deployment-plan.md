# Panduan Deployment - Track B (EC2 + Docker + ECR), Week 14

Lingkungan: AWS Academy Lab Project - Microservices and CI/CD Pipeline Builder, region us-east-1.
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
`item-service` (port 8081) dan `loan-service` (port 8080). Hasil yang benar:

- tabel `docker ps` berisi 2 container dengan status `Up`
- `{"service":"item-service","status":"ok"}`
- `{"dependencies":{"item-service":"ok"},"service":"loan-service","status":"ok"}`

Tunggu 30 detik, lalu `docker ps` sekali lagi sampai statusnya `(healthy)`.

**[Screenshot 13-docker-run-v2.png]** output di atas.

## 4. Buka port 8081 di security group

1. Console -> **EC2 -> Instances** -> pilih `aws-cloud9-labloan-dev-...`. Catat **Public IPv4 address**.
2. Tab **Security** -> klik nama security group -> **Edit inbound rules**.
3. Rule 8080 yang lama: pastikan Source masih **My IP** (kalau IP rumah/kampus berubah, pilih My IP lagi).
4. **Add rule**: Type **Custom TCP**, Port **8081**, Source **My IP**. **Save rules**.

**[Screenshot 14-security-group.png]** inbound rules 8080 dan 8081, keduanya dari IP kamu (`/32`).

## 5. Uji API dari laptop

Di laptop, buka terminal UCRT64 (MSYS2):

```bash
cd /c/Users/Nayla/Downloads/labloan/labloan
git checkout main && git pull
./tests/test_api.sh http://<Public-IP>:8080 http://<Public-IP>:8081 | tee evidence/test-api-output.txt
```

Baris terakhir harus `HASIL: 20 PASS, 0 FAIL`.

**[Screenshot 15-test-api-public.png]** bagian akhir output (terlihat IP publik dan ringkasan PASS).

Opsional: buka `http://<Public-IP>:8081/items` dan `http://<Public-IP>:8080/loans` di browser.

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

Kalau `docker ps` kosong, jalankan `./scripts/run_container.sh v2 v1` dulu.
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

## 9. Bukti keamanan

```bash
./scripts/check_secrets.sh
```

**[Screenshot 21-check-secrets.png]** dua baris `OK`.

Bukti security group sudah ada di screenshot 14, bukti scan image di screenshot 12.

## 10. Pindahkan file bukti ke laptop

File `.txt` yang dibuat di Cloud9 ada di folder `labloan/evidence/`. Di panel file Cloud9 (kiri),
klik kanan file -> **Download**, lalu simpan ke `C:\Users\Nayla\Downloads\labloan\labloan\evidence\`.
Simpan juga semua screenshot ke folder yang sama. Setelah itu, di UCRT64:

```bash
cd /c/Users/Nayla/Downloads/labloan/labloan
./scripts/check_secrets.sh
git add evidence
git commit -m "docs: bukti week 14 (deploy v2, tes API, persistensi, failure, log)"
git push
```

## 11. Selesai kerja

- Klik **End Lab**. Instance EC2 berhenti sehingga tidak memakai kredit.
- Setelah nilai keluar: ikuti bagian **Cleanup** di README (`./scripts/cleanup.sh`, hapus environment Cloud9).

---

## Checklist bukti week 14

- [ ] 10 Output build & push v2
- [ ] 11 Dua repo ECR
- [ ] 12 Hasil scan image
- [ ] 13 `docker ps` 2 container healthy + health OK
- [ ] 14 Security group 8080 & 8081 dari My IP
- [ ] 15 Tes API dari laptop: 20 PASS
- [ ] 16 Persistensi setelah container dibuat ulang
- [ ] 17 Persistensi setelah End Lab -> Start Lab
- [ ] 18 Failure & recovery: 5 PASS
- [ ] 19 Docker logs (JSON)
- [ ] 20 CloudWatch monitoring EC2
- [ ] 21 Cek secret OK
