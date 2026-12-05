// Halaman LabLoan. Semua teks dari server dimasukkan dengan textContent (bukan innerHTML)
// supaya data berbahaya tidak bisa menjalankan script di browser (cegah XSS).
"use strict";

const $ = (id) => document.getElementById(id);
let items = [];

async function api(method, path, body) {
  const res = await fetch(path, {
    method,
    headers: body ? { "Content-Type": "application/json" } : {},
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let data = null;
  try { data = text ? JSON.parse(text) : null; } catch (_) { data = null; }
  if (!res.ok) throw new Error((data && data.message) || ("HTTP " + res.status));
  return data;
}

function cell(row, value) {
  const td = document.createElement("td");
  td.textContent = value == null ? "-" : String(value);
  row.appendChild(td);
  return td;
}

function showMessage(text, isError) {
  const el = $("message");
  el.textContent = text;
  el.style.color = isError ? "#a00" : "#060";
}

async function loadHealth() {
  try {
    const h = await api("GET", "/health");
    $("health").textContent = "loan-service " + h.status + ", item-service " + h.dependencies["item-service"];
  } catch (err) {
    $("health").textContent = "tidak bisa dihubungi";
  }
}

async function loadItems() {
  const tbody = $("items");
  const select = document.querySelector("#loan-form select[name=itemId]");
  tbody.textContent = "";
  select.textContent = "";
  try {
    const [catalog, active] = await Promise.all([api("GET", "/catalog"), api("GET", "/loans?status=BORROWED")]);
    items = catalog;
    for (const item of items) {
      const borrowed = active.filter((l) => l.itemId === item.itemId).length;
      const available = Math.max(item.totalQuantity - borrowed, 0);
      const row = tbody.insertRow();
      [item.name, item.inventoryCode, item.location, item.condition, item.totalQuantity, available]
        .forEach((v) => cell(row, v));
      const opt = document.createElement("option");
      opt.value = item.itemId;
      opt.textContent = item.name + " (" + item.inventoryCode + ") - tersedia " + available;
      opt.disabled = available === 0 || item.condition !== "GOOD";
      select.appendChild(opt);
    }
    if (items.length === 0) {
      cell(tbody.insertRow(), "Belum ada alat.").colSpan = 6;
    }
  } catch (err) {
    cell(tbody.insertRow(), "Katalog tidak bisa dimuat: " + err.message).colSpan = 6;
  }
}

async function loadLoans() {
  const tbody = $("loans");
  tbody.textContent = "";
  const status = $("status-filter").value;
  try {
    const loans = await api("GET", "/loans" + (status ? "?status=" + encodeURIComponent(status) : ""));
    for (const loan of loans) {
      const row = tbody.insertRow();
      [loan.itemName, loan.borrowerName, loan.borrowerNim, loan.loanDate, loan.dueDate, loan.status]
        .forEach((v) => cell(row, v));
      const actions = cell(row, "");
      if (loan.status === "BORROWED") {
        const btn = document.createElement("button");
        btn.textContent = "Kembalikan";
        btn.addEventListener("click", () => returnLoan(loan.loanId));
        actions.appendChild(btn);
      }
    }
    if (loans.length === 0) {
      cell(tbody.insertRow(), "Belum ada peminjaman.").colSpan = 7;
    }
  } catch (err) {
    cell(tbody.insertRow(), "Data peminjaman tidak bisa dimuat: " + err.message).colSpan = 7;
  }
}

async function returnLoan(loanId) {
  try {
    await api("PUT", "/loans/" + encodeURIComponent(loanId), { status: "RETURNED" });
    showMessage("Alat sudah dikembalikan.", false);
  } catch (err) {
    showMessage("Gagal: " + err.message, true);
  }
  refresh();
}

$("loan-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const data = Object.fromEntries(new FormData(event.target).entries());
  try {
    await api("POST", "/loans", data);
    showMessage("Peminjaman berhasil dicatat.", false);
    event.target.reset();
    setToday();
  } catch (err) {
    showMessage("Gagal: " + err.message, true);
  }
  refresh();
});

$("status-filter").addEventListener("change", loadLoans);

function setToday() {
  const today = new Date().toISOString().slice(0, 10);
  const form = $("loan-form");
  form.loanDate.value = today;
  form.dueDate.value = today;
}

function refresh() {
  loadHealth();
  loadItems();
  loadLoans();
}

setToday();
refresh();
