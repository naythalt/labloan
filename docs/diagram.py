# Membuat docs/architecture.png (diagram as-built). Pemakaian: python3 docs/diagram.py docs/architecture.png
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch

fig, ax = plt.subplots(figsize=(14, 8.2), dpi=150)
ax.set_xlim(0, 140); ax.set_ylim(0, 82); ax.axis("off")

def box(x, y, w, h, title, lines=(), dashed=False, bold=True, fs=10, lw=1.2):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0.2,rounding_size=1.2",
                 fill=False, ec="black", lw=lw, ls="--" if dashed else "-"))
    ax.text(x + 1.2, y + h - 1.6, title, ha="left", va="top", fontsize=fs,
            fontweight="bold" if bold else "normal")
    for i, t in enumerate(lines):
        ax.text(x + 1.2, y + h - 4.6 - i * 2.4, t, ha="left", va="top", fontsize=8.3)

def arrow(x1, y1, x2, y2, label="", lx=None, ly=None, both=False, ha="center"):
    ax.annotate("", xy=(x2, y2), xytext=(x1, y1),
                arrowprops=dict(arrowstyle="<|-|>" if both else "-|>", color="black", lw=1.1))
    if label:
        ax.text(lx if lx is not None else (x1 + x2) / 2, ly if ly is not None else (y1 + y2) / 2,
                label, fontsize=8, ha=ha, va="center",
                bbox=dict(fc="white", ec="none", pad=0.6))

ax.text(70, 80, "LabLoan - Arsitektur As-Built (Week 14), Track B: EC2 + Docker + ECR",
        ha="center", va="top", fontsize=13, fontweight="bold")

# Pengguna
box(2, 34, 22, 16, "Pengguna (laptop)", ["browser / curl / UCRT64", "test_security.sh public"])

# AWS cloud
box(30, 4, 108, 70, "AWS Academy Lab Project - region us-east-1", dashed=True)
box(33, 6, 70, 64, "Default VPC - public subnet", dashed=True, bold=False, fs=9)
box(36, 8, 64, 58, "Security group instance Cloud9", ["Inbound: hanya TCP 8080 dari My IP (/32), 8081 tertutup"],
    dashed=True, bold=False, fs=9)
box(39, 11, 58, 46, "Amazon EC2 (Cloud9 env labloan-dev, t3.small, Amazon Linux)", fs=9.5)
box(42, 14, 52, 37, "Docker Engine - network bridge labloan-net", bold=False, fs=9)

box(44, 29, 19, 13, "loan-service", ["Flask + Gunicorn", "port 8080, image v2", "user non-root"])
box(73, 29, 19, 13, "item-service", ["Flask + Gunicorn", "127.0.0.1:8081, image v1", "tidak dibuka ke internet"])
arrow(63.4, 33, 72.6, 33)
ax.text(68, 37.5, "HTTP GET\n/items/{id}\ncek alat\n& stok", ha="center", va="center", fontsize=7.4)

box(44, 17, 19, 8, "volume loan-data", ["SQLite loans.db"], bold=False, fs=8.5)
box(73, 17, 19, 8, "volume item-data", ["SQLite items.db"], bold=False, fs=8.5)
arrow(53.5, 29, 53.5, 25.4)
arrow(82.5, 29, 82.5, 25.4)

# User -> containers (lewat security group)
arrow(24.2, 38, 43.6, 38)
ax.text(28.4, 39.6, "HTTP :8080", ha="center", fontsize=7.6)
ax.plot([24.2, 35.4], [46, 46], color="black", lw=1.1, ls=":")
ax.text(29.8, 47.6, ":8081 ditolak", ha="center", fontsize=7.6)
ax.text(35.6, 46, "X", ha="center", va="center", fontsize=10, fontweight="bold")

# ECR, IAM, CloudWatch
box(108, 46, 27, 22, "Amazon ECR (private)", ["repo loan-service", "  tag v1, v2", "repo item-service", "  tag v1", "scan on push: aktif"])
arrow(108, 52, 97.4, 50, "docker pull", lx=102.5, ly=54)
box(108, 25, 27, 16, "IAM", ["role voclabs (lab)", "kredensial sementara Cloud9", "untuk push/pull ECR", "tidak ada secret di Git"])
box(108, 7, 27, 14, "Observability", ["docker logs (log JSON)", "Docker HEALTHCHECK", "CloudWatch: metrik EC2", "(CPU, network)"])
arrow(97, 17, 108, 14)

fig.text(0.5, 0.01, "Kedua container berjalan di 1 EC2 yang sama untuk menghemat kredit. restart policy: unless-stopped. "
         "Data tetap ada walau container dihapus karena disimpan di Docker volume.", ha="center", fontsize=8.3)
plt.savefig(sys.argv[1], bbox_inches="tight", facecolor="white")
