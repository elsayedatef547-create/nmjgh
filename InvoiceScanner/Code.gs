// ===== Google Apps Script: مزامنة المخزون + الفواتير مع شيت Productos Odoo (v33) =====
// الجديد في v33: الكميات بتتغيّر بـ «حركات» (stock_ops) كل حركة بتتطبّق مرة واحدة بس حسب رقمها (تاب Stock_Ops)، فجهازين أو إعادة إرسال مفيش لخبطة. رفع الأصناف (qtyMode=ops) ميغيّرش كمية صنف موجود.
// v32: عمود «مكان الرف» (العمود N) بيتقرا ويتكتب. بيتكتب بس لو التطبيق بعت مكان (مبيمسحش مكان موجود). لو العمود N عندك مستخدم لحاجة تانية غيّر C.shelf تحت لعمود فاضي.
// الجديد في v31: عمود «أُضيف للمخزون» في تاب Facturas عشان فاتورة التوريد متتضافش للمخزون مرتين من جهازين.
// الجديد في v30: مسح منتجات (products_delete)، والرفع بالفرق عشان جهازين ميكتبوش فوق بعض (base + qtys). v29: كلمة السر تتقرا من Script Properties (اسمها SECRET) لو موجودة، وكتابة أصناف الفواتير بقت «اكتب الأول وامسح الزيادة» عشان مانخسرش بيانات لو السكربت وقف في النص.
// الجديد في v28: عمود «الخصم %» في تاب Facturas (نسبة خصم الفاتورة). v27: حماية من تخمين كلمة السر (قفل 10 دقايق بعد 8 محاولات غلط).
// تابّين جداد بيتعملوا تلقائيًا للفواتير: Facturas (الفواتير) و Facturas_Items (أصناف كل فاتورة).
// بعد اللصق: Deploy > Manage deployments > Edit > New version > Deploy (نفس الرابط).
// الأعمدة (حسب الشيت بتاعك):
// A External ID | B Name | C Product Type | D Internal Reference (SKU) | E Barcode
// F Sales Price | G Cost | H Weight | I Sales Description | J الصورة (=IMAGE) | K..L (ملاحظات) | M الكمية (Existencias)
// السكربت بيقرأ B, D, E, F, G, J (الصورة), M. وبيكتب B, D, E, F, G, M بس. عمود الصورة بيقرأه بس ومبيكتبش فوق المعادلات.

// ⚠️ كلمة السر الافتراضية ضعيفة (5 أرقام). الأفضل ماتكتبهاش في الكود خالص:
//    Project Settings (⚙️) > Script Properties > Add property: الاسم SECRET والقيمة جملة طويلة (16+ حرف).
//    وبعدين اكتب نفس الجملة في التطبيق على كل جهاز (الإعدادات > مزامنة مع Google Sheets).
//    لو الـ property مش موجودة بيستخدم القيمة الافتراضية تحت (عشان السكربت القديم يفضل شغال).
const SECRET = PropertiesService.getScriptProperties().getProperty('SECRET') || '01012';

// حماية من التخمين: بعد MAX_FAILS محاولة بكلمة سر غلط، السكربت بيرفض أي طلب (حتى الصح) لمدة LOCK_SECONDS.
// الطلب من غير كلمة سر خالص (فتح الرابط في المتصفح مثلًا) مبيتحسبش محاولة.
const MAX_FAILS = 8;
const LOCK_SECONDS = 600;

function authCheck_(key) {
  const provided = (key === null || key === undefined) ? '' : String(key);
  if (!provided) return { ok: false, error: 'unauthorized' };
  const cache = CacheService.getScriptCache();
  const fails = Number(cache.get('auth_fails') || 0);
  if (fails >= MAX_FAILS) return { ok: false, error: 'locked: كتير محاولات غلط، جرّب بعد 10 دقايق' };
  if (provided === SECRET) {
    if (fails) cache.remove('auth_fails');
    return { ok: true };
  }
  cache.put('auth_fails', String(fails + 1), LOCK_SECONDS);
  return { ok: false, error: 'unauthorized' };
}
const SHEET_NAME = 'Productos Odoo';     // اسم التاب. لو مش موجود بياخد أول تاب
const COLS = 14;                          // A..N
const C = { name: 1, sku: 3, barcode: 4, price: 5, cost: 6, stock: 12, image: 9, shelf: 13 };   // image = العمود J (Imagen verificada)

function sheet_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  const sh = ss.getSheetByName(SHEET_NAME) || ss.getSheets()[0];
  if (sh.getMaxColumns() < COLS) sh.insertColumnsAfter(sh.getMaxColumns(), COLS - sh.getMaxColumns());
  const shelfHead = sh.getRange(1, C.shelf + 1);
  if (!str_(shelfHead.getValue())) shelfHead.setValue('مكان الرف').setFontWeight('bold');
  return sh;
}

function out_(obj) {
  return ContentService.createTextOutput(JSON.stringify(obj))
    .setMimeType(ContentService.MimeType.JSON);
}

function str_(v) {
  return (v === null || v === undefined) ? '' : String(v).trim();
}

// يحوّل "21,00 €" أو 0,300 أو 21 لرقم. لو مش رقم (زي "Sin dato") يرجع NaN
function num_(v) {
  if (typeof v === 'number') return v;
  let s = str_(v).replace(/[^0-9,.\-]/g, '');
  if (!s) return NaN;
  if (s.indexOf(',') > -1 && s.indexOf('.') > -1) s = s.replace(/\./g, '').replace(',', '.');
  else s = s.replace(',', '.');
  return Number(s);
}

function numOr0_(v) {
  const n = num_(v);
  return isNaN(n) ? 0 : n;
}

function key_(v) {
  return str_(v).toLowerCase();
}

function mark_(dirty, col, row) {
  (dirty[col] = dirty[col] || {})[row] = true;
}

function readData_(sh) {
  const n = Math.max(sh.getLastRow() - 1, 0);
  return n > 0 ? sh.getRange(2, 1, n, COLS).getValues() : [];
}

// يستخرج رابط الصورة من الخلية: نص عادي أو =IMAGE("...") أو صورة داخل الخلية
function image_(value, formula) {
  if (formula) {
    const m = String(formula).match(/https?:\/\/[^"')\s]+/);
    if (m) return m[0];
  }
  if (value && typeof value === 'object' && typeof value.getContentUrl === 'function') {
    try { return value.getUrl() || value.getContentUrl() || ''; } catch (err) { return ''; }
  }
  const s = str_(value);
  const m2 = s.match(/https?:\/\/[^\s,;"')]+/);
  return m2 ? m2[0] : (s.indexOf('//') === 0 ? 'https:' + s : '');
}

function doGet(e) {
  const auth = authCheck_(e && e.parameter ? e.parameter.key : '');
  if (!auth.ok) return out_({ ok: false, error: auth.error });
  if (e.parameter.action === 'invoices') return out_(invoicesGet_());
  const sh = sheet_();
  const data = readData_(sh);
  const imgFormulas = data.length ? sh.getRange(2, C.image + 1, data.length, 1).getFormulas() : [];
  const rows = [];
  data.forEach(function (r, i) {
    const barcode = str_(r[C.barcode]);
    const sku = str_(r[C.sku]);
    if (!barcode && !sku) return;
    const stock = num_(r[C.stock]);
    rows.push({
      barcode: barcode,
      sku: sku,
      name: str_(r[C.name]),
      price: numOr0_(r[C.price]),
      cost: numOr0_(r[C.cost]),
      qty: isNaN(stock) ? null : stock,
      shelf: str_(r[C.shelf]),
      image: image_(r[C.image], imgFormulas[i] && imgFormulas[i][0])
    });
  });
  return out_({ ok: true, rows: rows });
}

function doPost(e) {
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    const body = JSON.parse(e.postData.contents);
    const auth = authCheck_(body.key);
    if (!auth.ok) return out_({ ok: false, error: auth.error });
    if (body.action === 'invoices_push') return out_(invoicesPush_(body.invoices || []));
    if (body.action === 'products_delete') return out_(productsDelete_(body.items || []));
    if (body.action === 'stock_ops') return out_(stockOps_(body.ops || []));

    const sh = sheet_();
    const lastRow = sh.getLastRow();
    const data = readData_(sh);
    const originalCount = data.length;

    const byBarcode = {};
    const bySku = {};
    data.forEach(function (r, i) {
      const b = str_(r[C.barcode]);
      if (b) {
        if (byBarcode[b] === undefined) byBarcode[b] = [];
        byBarcode[b].push(i);
      }
      const s = key_(r[C.sku]);
      if (s) bySku[s] = i;
    });

    const dirty = {};
    const qtys = {};   // الكمية النهائية لكل صنف بعد الدمج (للتطبيقات القديمة)
    const finals = {}; // rid → الكمية النهائية للأصناف الموجودة
    const created = []; // rid للأصناف اللي اتعملت جديدة في الشيت
    const opsMode = body.qtyMode === 'ops';
    let added = 0, updated = 0;

    (body.rows || []).forEach(function (x) {
      const barcode = str_(x.barcode);
      const sku = str_(x.sku);
      if (!barcode && !sku) return;

      // المطابقة بالـ SKU الأول (فريد). نفس الباركود بـ SKU مختلف = منتج مختلف.
      let i;
      if (sku && bySku[key_(sku)] !== undefined) {
        i = bySku[key_(sku)];
      } else if (barcode && byBarcode[barcode] !== undefined) {
        const candidates = byBarcode[barcode];
        for (let k = 0; k < candidates.length; k++) {
          const rowSku = key_(data[candidates[k]][C.sku]);
          if (!sku || !rowSku) { i = candidates[k]; break; }
        }
      }

      const price = Number(x.price) || 0;
      const cost = Number(x.cost) || 0;
      const qty = Number(x.qty) || 0;
      const name = str_(x.name);
      const image = str_(x.image);
      const shelf = str_(x.shelf);
      const rid = str_(x.rid);

      if (i !== undefined) {
        const r = data[i];
        if (name && r[C.name] !== name) { r[C.name] = name; mark_(dirty, C.name, i); }
        if (sku && !str_(r[C.sku])) { r[C.sku] = sku; mark_(dirty, C.sku, i); }
        if (barcode && !str_(r[C.barcode])) { r[C.barcode] = barcode; mark_(dirty, C.barcode, i); }
        if (price > 0 && num_(r[C.price]) !== price) { r[C.price] = price; mark_(dirty, C.price, i); }
        if (cost > 0 && num_(r[C.cost]) !== cost) { r[C.cost] = cost; mark_(dirty, C.cost, i); }
        const oldStock = num_(r[C.stock]);
        // الرفع بالفرق: لو التطبيق بعت base (آخر كمية كان يعرفها)، نضيف (الكمية - base) على الموجود في الشيت الآن.
        // كده لو جهازين خصموا مع بعض الاتنين يتسجّلوا. من غير base (تطبيق قديم) بيكتب الكمية زي ما هي.
        const hasBase = x.base !== undefined && x.base !== null && x.base !== '' && !isNaN(Number(x.base));
        let newQty = qty;
        if (hasBase && !isNaN(oldStock)) newQty = Math.round((oldStock + (qty - Number(x.base))) * 10000) / 10000;
        if (newQty < 0) newQty = 0;
        // الوضع الجديد (ops): الكمية بتتغيّر بحركات المخزون بس، فرفع الأصناف ميلمسش كمية صنف موجود
        if (!opsMode) {
          // لو الخانة نص زي "Sin dato" والكمية 0 ما نمسحش النص
          if ((newQty !== 0 || !isNaN(oldStock)) && oldStock !== newQty) { r[C.stock] = newQty; mark_(dirty, C.stock, i); }
        }
        const finalStock = num_(r[C.stock]);
        if (!isNaN(finalStock)) { qtys[sku ? key_(sku) : barcode] = finalStock; if (rid) finals[rid] = finalStock; }
        if (shelf && str_(r[C.shelf]) !== shelf) { r[C.shelf] = shelf; mark_(dirty, C.shelf, i); }
        // عمود الصورة للقراءة فقط (فيه معادلات =IMAGE) فمبنكتبش فيه للصفوف الموجودة
        updated++;
      } else {
        const r = new Array(COLS).fill('');
        r[C.name] = name;
        r[C.sku] = sku;
        r[C.barcode] = barcode;
        r[C.price] = price > 0 ? price : '';
        r[C.cost] = cost > 0 ? cost : '';
        r[C.stock] = qty;
        r[C.shelf] = shelf;
        qtys[sku ? key_(sku) : barcode] = qty;
        if (rid) created.push(rid);
        r[C.image] = image ? '=IMAGE("' + image.replace(/"/g, '') + '")' : '';   // نفس شكل باقي الصفوف (معادلة IMAGE)
        data.push(r);
        const idx = data.length - 1;
        if (barcode) {
          if (byBarcode[barcode] === undefined) byBarcode[barcode] = [];
          byBarcode[barcode].push(idx);
        }
        if (sku) bySku[key_(sku)] = idx;
        added++;
      }
    });

    // كتابة الخلايا اللي اتغيرت بس (على دفعات متتالية) عشان مانلمسش المعادلات في باقي الصفوف
    if (originalCount > 0) {
      Object.keys(dirty).forEach(function (key) {
        const col = Number(key);
        const rows = Object.keys(dirty[key]).map(Number).sort(function (a, b) { return a - b; });
        let k = 0;
        while (k < rows.length) {
          let end = k;
          while (end + 1 < rows.length && rows[end + 1] === rows[end] + 1) end++;
          const start = rows[k], last = rows[end];
          const values = data.slice(start, last + 1).map(function (r) { return [r[col]]; });
          const target = sh.getRange(start + 2, col + 1, last - start + 1, 1);
          if (col === C.shelf) target.setNumberFormat('@');   // مكان الرف نص (عشان 1-3 ميتحولش لتاريخ)
          target.setValues(values);
          k = end + 1;
        }
      });
    }

    // الصفوف الجديدة تتضاف في آخر الشيت
    const newRows = data.slice(originalCount);
    if (newRows.length > 0) {
      const startRow = Math.max(lastRow, 1) + 1;
      ensureRows_(sh, startRow + newRows.length - 1);   // لو الشيت مفيهوش صفوف فاضية كفاية نزوّدها (من غير كده الإضافة بتفشل)
      sh.getRange(startRow, C.sku + 1, newRows.length, 2).setNumberFormat('@'); // SKU والباركود نص
      sh.getRange(startRow, C.shelf + 1, newRows.length, 1).setNumberFormat('@'); // مكان الرف نص
      sh.getRange(startRow, 1, newRows.length, COLS).setValues(newRows);
    }

    return out_({ ok: true, added: added, updated: updated, qtys: qtys, finals: finals, created: created });
  } catch (err) {
    return out_({ ok: false, error: String(err) });
  } finally {
    lock.releaseLock();
  }
}


// مسح منتجات من الشيت (بيتنادى من doPost جوه الـ lock). المطابقة بالـ SKU لو موجود، وإلا بالباركود.
const OPS_SHEET = 'Stock_Ops';

function opsSheet_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sh = ss.getSheetByName(OPS_SHEET);
  if (!sh) {
    sh = ss.insertSheet(OPS_SHEET);
    sh.getRange(1, 1, 1, 2).setValues([['رقم الحركة', 'الوقت']]).setFontWeight('bold');
    sh.setFrozenRows(1);
  }
  return sh;
}

// تطبيق حركات المخزون: كل حركة (رقمها id) بتتطبّق مرة واحدة بس مهما اتبعتت. الحركة = فرق (+ توريد / - خصم).
function stockOps_(ops) {
  const sh = sheet_();
  const data = readData_(sh);
  const byBarcode = {};
  const bySku = {};
  data.forEach(function (r, i) {
    const b = str_(r[C.barcode]);
    if (b) { if (byBarcode[b] === undefined) byBarcode[b] = []; byBarcode[b].push(i); }
    const s = key_(r[C.sku]);
    if (s) bySku[s] = i;
  });

  const opsSh = opsSheet_();
  const opsLast = opsSh.getLastRow();
  const seen = {};
  if (opsLast > 1) {
    opsSh.getRange(2, 1, opsLast - 1, 1).getValues().forEach(function (r) { if (r[0] !== '') seen[String(r[0])] = true; });
  }

  const applied = [];
  const missing = [];
  const rowOf = {};
  const newIds = [];
  const dirtyRows = {};

  ops.forEach(function (op) {
    const id = str_(op.id);
    if (!id) return;
    const sku = str_(op.sku);
    const barcode = str_(op.barcode);
    let i;
    if (sku && bySku[key_(sku)] !== undefined) {
      i = bySku[key_(sku)];
    } else if (barcode && byBarcode[barcode] !== undefined) {
      const candidates = byBarcode[barcode];
      for (let k = 0; k < candidates.length; k++) {
        const rowSku = key_(data[candidates[k]][C.sku]);
        if (!sku || !rowSku) { i = candidates[k]; break; }
      }
    }
    if (i === undefined) { missing.push(id); return; }
    rowOf[id] = i;
    if (!seen[id]) {
      const old = num_(data[i][C.stock]);
      const base = isNaN(old) ? 0 : old;
      data[i][C.stock] = Math.round((base + (Number(op.delta) || 0)) * 10000) / 10000;
      dirtyRows[i] = true;
      seen[id] = true;
      newIds.push(id);
    }
    applied.push(id);
  });

  // نكتب الكميات الأول وبعدها أرقام الحركات (لو السكربت وقف في النص الأسوأ إننا نعيد حركة، مش نضيّعها)
  Object.keys(dirtyRows).forEach(function (key) {
    const i = Number(key);
    sh.getRange(i + 2, C.stock + 1).setValue(data[i][C.stock]);
  });
  if (newIds.length > 0) {
    const stamp = new Date();
    opsSh.getRange(opsSh.getLastRow() + 1, 1, newIds.length, 2).setValues(newIds.map(function (id) { return [id, stamp]; }));
    // تنضيف: نحتفظ بآخر 20000 حركة بس
    if (opsSh.getLastRow() > 20000) opsSh.deleteRows(2, 10000);
  }
  SpreadsheetApp.flush();

  const finals = {};
  applied.forEach(function (id) {
    const v = num_(data[rowOf[id]][C.stock]);
    if (!isNaN(v)) finals[id] = v;
  });
  return { ok: true, applied: applied, missing: missing, finals: finals };
}

function productsDelete_(items) {
  const sh = sheet_();
  const data = readData_(sh);
  const toDelete = {};
  let count = 0;
  items.forEach(function (x) {
    const sku = key_(x.sku);
    const barcode = str_(x.barcode);
    if (!sku && !barcode) return;
    const hits = [];
    data.forEach(function (r, i) {
      const rSku = key_(r[C.sku]);
      const rBar = str_(r[C.barcode]);
      if (sku) {
        if (rSku === sku) hits.push(i);
      } else if (barcode && rBar === barcode && !rSku) {
        hits.push(i);
      }
    });
    // لو مفيش SKU وملقيناش صف من غير SKU، نمسح بالباركود بس لو صف واحد (منمسحش أصناف تانية بنفس الباركود)
    if (!sku && !hits.length && barcode) {
      data.forEach(function (r, i) { if (str_(r[C.barcode]) === barcode) hits.push(i); });
      if (hits.length !== 1) hits.length = 0;
    }
    hits.forEach(function (i) { toDelete[i] = true; });
  });
  const rows = Object.keys(toDelete).map(Number).sort(function (a, b) { return b - a; });
  if (rows.length > 200) return { ok: false, error: 'too many deletes: ' + rows.length };
  rows.forEach(function (i) { sh.deleteRow(i + 2); count++; });
  return { ok: true, deleted: count };
}

// =====================================================================
// الفواتير: تابّين (Facturas + Facturas_Items). الصف الأول عناوين.
// =====================================================================
const INV_SHEET = 'Facturas';
const ITEMS_SHEET = 'Facturas_Items';
const INV_HEADERS = ['ID', 'العنوان', 'المورد', 'التاريخ', 'الحالة', 'النوع', 'الضريبة', 'الإجمالي', 'ملاحظات', 'البصمة', 'آخر تحديث', 'الخصم %', 'أُضيف للمخزون'];
const ITEM_HEADERS = ['ID الفاتورة', '#', 'الصنف', 'الكود', 'الكمية', 'سعر الوحدة', 'سعر مخصص', 'الإجمالي', 'مجهّز', 'المخصوم من المخزون', 'مفتاح المطابقة'];

function invSheet_(name, headers) {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sh = ss.getSheetByName(name);
  if (!sh) {
    sh = ss.insertSheet(name);
    sh.getRange(1, 1, 1, headers.length).setValues([headers]).setFontWeight('bold');
    sh.setFrozenRows(1);
  }
  if (sh.getMaxColumns() < headers.length) sh.insertColumnsAfter(sh.getMaxColumns(), headers.length - sh.getMaxColumns());
  // لو التاب موجود من نسخة قديمة وناقصه عناوين أعمدة جديدة (زي «الخصم %») نضيفها من غير ما نلمس الباقي
  const head = sh.getRange(1, 1, 1, headers.length).getValues()[0];
  head.forEach(function (h, i) {
    if (!str_(h)) sh.getRange(1, i + 1).setValue(headers[i]).setFontWeight('bold');
  });
  return sh;
}

function ensureRows_(sh, count) {
  if (sh.getMaxRows() < count + 1) sh.insertRowsAfter(sh.getMaxRows(), count + 1 - sh.getMaxRows());
}

function invoicesGet_() {
  const inv = invSheet_(INV_SHEET, INV_HEADERS);
  const itm = invSheet_(ITEMS_SHEET, ITEM_HEADERS);
  const invRows = inv.getLastRow() > 1 ? inv.getRange(2, 1, inv.getLastRow() - 1, INV_HEADERS.length).getValues() : [];
  const itemRows = itm.getLastRow() > 1 ? itm.getRange(2, 1, itm.getLastRow() - 1, ITEM_HEADERS.length).getValues() : [];

  const byInvoice = {};
  itemRows.forEach(function (r) {
    const id = str_(r[0]);
    if (!id) return;
    (byInvoice[id] = byInvoice[id] || []).push({
      sortIndex: Number(r[1]) || 0,
      name: str_(r[2]),
      code: str_(r[3]),
      qty: numOr0_(r[4]),
      unitPrice: numOr0_(r[5]),
      customPrice: numOr0_(r[6]),
      total: numOr0_(r[7]),
      prepared: Number(r[8]) === 1 || r[8] === true,
      stockDeducted: numOr0_(r[9]),
      matchedKey: str_(r[10])
    });
  });

  const invoices = [];
  invRows.forEach(function (r) {
    const id = str_(r[0]);
    if (!id) return;
    const items = (byInvoice[id] || []).sort(function (a, b) { return a.sortIndex - b.sortIndex; });
    invoices.push({
      id: id,
      title: str_(r[1]),
      supplier: str_(r[2]),
      date: str_(r[3]),
      status: str_(r[4]),
      kind: str_(r[5]),
      taxMode: str_(r[6]),
      discountPercent: numOr0_(r[11]),
      addedToInventory: Number(r[12]) === 1 || r[12] === true,
      notes: str_(r[8]),
      fp: str_(r[9]),
      items: items
    });
  });
  return { ok: true, invoices: invoices };
}

function invoicesPush_(list) {
  const inv = invSheet_(INV_SHEET, INV_HEADERS);
  const itm = invSheet_(ITEMS_SHEET, ITEM_HEADERS);
  if (!list.length) return { ok: true, invoicesSaved: 0 };

  // --- الفواتير: تحديث الموجود أو إضافة جديد (بالـ ID)
  const invLast = inv.getLastRow();
  const existing = invLast > 1 ? inv.getRange(2, 1, invLast - 1, INV_HEADERS.length).getValues() : [];
  const rowOf = {};
  existing.forEach(function (r, i) { rowOf[str_(r[0])] = i; });
  const now = new Date();

  list.forEach(function (x) {
    const id = str_(x.id);
    if (!id) return;
    const row = [id, str_(x.title), str_(x.supplier), str_(x.date), str_(x.status), str_(x.kind),
                 str_(x.taxMode), Number(x.total) || 0, str_(x.notes), str_(x.fp), now,
                 Number(x.discountPercent) || 0, x.addedToInventory ? 1 : 0];
    if (rowOf[id] !== undefined) {
      existing[rowOf[id]] = row;
    } else {
      existing.push(row);
      rowOf[id] = existing.length - 1;
    }
  });

  ensureRows_(inv, existing.length);
  inv.getRange(2, 1, existing.length, 7).setNumberFormat('@');
  inv.getRange(2, 9, existing.length, 2).setNumberFormat('@');
  inv.getRange(2, 1, existing.length, INV_HEADERS.length).setValues(existing);

  // --- الأصناف: نشيل أصناف الفواتير المرفوعة ونكتبها من جديد
  const pushed = {};
  list.forEach(function (x) { pushed[str_(x.id)] = true; });
  const itemLast = itm.getLastRow();
  let kept = [];
  if (itemLast > 1) {
    kept = itm.getRange(2, 1, itemLast - 1, ITEM_HEADERS.length).getValues()
      .filter(function (r) { return !pushed[str_(r[0])]; });
  }
  const added = [];
  list.forEach(function (x) {
    const id = str_(x.id);
    if (!id) return;
    (x.items || []).forEach(function (it, k) {
      added.push([id, Number(it.sortIndex) || k, str_(it.name), str_(it.code), Number(it.qty) || 0,
                  Number(it.unitPrice) || 0, Number(it.customPrice) || 0, Number(it.total) || 0,
                  it.prepared ? 1 : 0, Number(it.stockDeducted) || 0, str_(it.matchedKey)]);
    });
  });
  const all = kept.concat(added);

  // نكتب الجديد الأول وبعدين نمسح الصفوف الزيادة. (الأول كان بيمسح كله وبعدين يكتب، فلو السكربت وقف في النص كل الأصناف كانت بتضيع)
  if (all.length) {
    ensureRows_(itm, all.length);
    itm.getRange(2, 1, all.length, 1).setNumberFormat('@');   // ID
    itm.getRange(2, 3, all.length, 2).setNumberFormat('@');   // الصنف + الكود
    itm.getRange(2, 11, all.length, 1).setNumberFormat('@');  // مفتاح المطابقة
    itm.getRange(2, 1, all.length, ITEM_HEADERS.length).setValues(all);
  }
  const leftover = (itemLast - 1) - all.length;
  if (leftover > 0) {
    itm.getRange(all.length + 2, 1, leftover, ITEM_HEADERS.length).clearContent();
  }
  return { ok: true, invoicesSaved: list.length };
}
