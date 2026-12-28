import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { FormEvent } from "react";
import type { Session } from "@supabase/supabase-js";
import { cacheProducts, cacheWorkspace, queueSaleWithStockReservation, readCachedProducts, readCachedWorkspace, readQueuedSales, removeQueuedSale } from "./lib/offline";
import type { QueuedSale } from "./lib/offline";
import { translate } from "./lib/i18n";
import type { Language, MessageKey } from "./lib/i18n";
import { isSupabaseConfigured, supabase } from "./lib/supabase";

type View = "overview" | "pos" | "products" | "inventory" | "sales" | "customers" | "employees" | "purchasing" | "finance" | "settings";
type PaymentMethod = "cash" | "card" | "mobile_money" | "credit";
interface Product {
  id: string;
  store_id: string;
  sku: string;
  barcode: string | null;
  name: string;
  cost_price: number;
  retail_price: number;
  wholesale_price: number;
  wholesale_min_qty: number;
  taxable: boolean;
  active: boolean;
  quantity: number;
  reorder_level: number;
}
interface Customer {
  id: string;
  name: string;
  phone: string;
  email: string;
  tier: "retail" | "wholesale" | "vip";
  credit_limit: number;
  balance: number;
  loyalty_points: number;
}
interface SaleSummary {
  id: string;
  transaction_no: string;
  total: number;
  tax_amount: number;
  subtotal: number;
  discount_amount: number;
  currency_code: string;
  created_at: string;
  status: "completed" | "partially_refunded" | "refunded";
}
interface Profile { id: string; store_id: string | null; role_id: string | null; full_name: string; }
interface PaymentLine { method: PaymentMethod; amount: string; }
interface ReceiptData {
  number: string;
  total: number;
  tax: number;
  change: number;
  at: string;
  items: Array<{ name: string; sku: string; quantity: number; unitPrice: number; total: number }>;
  payments: Array<{ method: PaymentMethod; amount: number }>;
}
interface ProductForm {
  id?: string;
  name: string;
  sku: string;
  barcode: string;
  cost_price: string;
  retail_price: string;
  wholesale_price: string;
  wholesale_min_qty: string;
  taxable: boolean;
}
interface CustomerForm {
  id?: string;
  name: string;
  phone: string;
  email: string;
  tier: Customer["tier"];
  credit_limit: string;
}
interface RefundLine {
  sale_item_id: string;
  product_name: string;
  sku: string;
  quantity: number;
  unit_price: number;
  remaining_quantity: number;
  refund_quantity: string;
}
interface Role { id: string; name: string; description: string }
interface Employee { id: string; full_name: string; active: boolean; role_id: string | null; store_id: string | null }

const emptyProduct: ProductForm = {
  name: "", sku: "", barcode: "", cost_price: "0", retail_price: "0",
  wholesale_price: "0", wholesale_min_qty: "1", taxable: true
};
const paymentMethods: PaymentMethod[] = ["cash", "card", "mobile_money", "credit"];

function money(value: number, currency = "MMK"): string {
  return new Intl.NumberFormat(undefined, { style: "currency", currency, maximumFractionDigits: 2 }).format(value);
}

function errorText(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

function App() {
  const [language, setLanguage] = useState<Language>(() => {
    const stored = window.localStorage.getItem("buchay-language");
    return stored === "my" || stored === "zh" ? stored : "en";
  });
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [online, setOnline] = useState(navigator.onLine);
  const [profile, setProfile] = useState<Profile | null>(null);
  const [storeName, setStoreName] = useState("");
  const [permissions, setPermissions] = useState<Set<string>>(new Set());
  const [view, setView] = useState<View>("pos");
  const [products, setProducts] = useState<Product[]>([]);
  const [customers, setCustomers] = useState<Customer[]>([]);
  const [sales, setSales] = useState<SaleSummary[]>([]);
  const [taxRate, setTaxRate] = useState(0.05);
  const [search, setSearch] = useState("");
  const [cart, setCart] = useState<Record<string, number>>({});
  const [saleType, setSaleType] = useState<"retail" | "wholesale">("retail");
  const [customerId, setCustomerId] = useState("");
  const [discount, setDiscount] = useState("0");
  const [payments, setPayments] = useState<PaymentLine[]>([{ method: "cash", amount: "" }]);
  const [productForm, setProductForm] = useState<ProductForm | null>(null);
  const [customerForm, setCustomerForm] = useState<CustomerForm | null>(null);
  const [selectedCustomer, setSelectedCustomer] = useState<Customer | null>(null);
  const [customerSales, setCustomerSales] = useState<SaleSummary[]>([]);
  const [employees, setEmployees] = useState<Employee[]>([]);
  const [roles, setRoles] = useState<Role[]>([]);
  const [employeeForm, setEmployeeForm] = useState<{ userId: string; name: string; roleId: string } | null>(null);
  const [refundTarget, setRefundTarget] = useState<SaleSummary | null>(null);
  const [refundLines, setRefundLines] = useState<RefundLine[]>([]);
  const [refundReason, setRefundReason] = useState("");
  const [refundMethod, setRefundMethod] = useState<"cash" | "card" | "mobile_money" | "credit">("cash");
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");
  const [queuedCount, setQueuedCount] = useState(0);
  const [receipt, setReceipt] = useState<ReceiptData | null>(null);
  const searchRef = useRef<HTMLInputElement>(null);
  const t = useCallback((key: MessageKey) => translate(language, key), [language]);

  useEffect(() => {
    window.localStorage.setItem("buchay-language", language);
    document.documentElement.lang = language === "my" ? "my" : language === "zh" ? "zh-CN" : "en";
  }, [language]);

  useEffect(() => {
    const onlineHandler = () => setOnline(true);
    const offlineHandler = () => setOnline(false);
    window.addEventListener("online", onlineHandler);
    window.addEventListener("offline", offlineHandler);
    return () => {
      window.removeEventListener("online", onlineHandler);
      window.removeEventListener("offline", offlineHandler);
    };
  }, []);

  useEffect(() => {
    if (!supabase) {
      setLoading(false);
      return;
    }
    let active = true;
    void supabase.auth.getSession().then(({ data, error: authError }) => {
      if (!active) return;
      if (authError) setError(authError.message);
      setSession(data.session);
      setLoading(false);
    });
    const { data: listener } = supabase.auth.onAuthStateChange((_event, currentSession) => {
      setSession(currentSession);
      if (!currentSession) {
        setProfile(null);
        setProducts([]);
        setSales([]);
        setPermissions(new Set());
      }
    });
    return () => {
      active = false;
      listener.subscription.unsubscribe();
    };
  }, []);

  const loadWorkspace = useCallback(async () => {
    if (!supabase || !session?.user) return;
    setError("");
    try {
      const { data: profileRow, error: profileError } = await supabase
        .from("users")
        .select("id, store_id, role_id, full_name")
        .eq("id", session.user.id)
        .maybeSingle();
      if (profileError) throw profileError;
      if (!profileRow) {
        setProfile(null);
        return;
      }
      const nextProfile = profileRow as Profile;
      setProfile(nextProfile);
      if (nextProfile.store_id) {
        const [storeResult, productsResult, inventoryResult, salesResult, customerResult, taxResult, permissionResult, employeeResult, roleResult] =
          await Promise.all([
            supabase.from("stores").select("name").eq("id", nextProfile.store_id).maybeSingle(),
            supabase.from("products").select("*").eq("store_id", nextProfile.store_id).eq("active", true).order("name"),
            supabase.from("inventory").select("product_id, quantity, reorder_level").eq("store_id", nextProfile.store_id),
            supabase.from("sales").select("id, transaction_no, total, tax_amount, subtotal, discount_amount, currency_code, created_at, status").eq("store_id", nextProfile.store_id).order("created_at", { ascending: false }).limit(50),
            supabase.from("customers").select("id, name, phone, email, tier, credit_limit, balance, loyalty_points").eq("store_id", nextProfile.store_id).eq("active", true).order("name"),
            supabase.from("tax_settings").select("tax_rate").eq("store_id", nextProfile.store_id).maybeSingle(),
            nextProfile.role_id
              ? supabase.from("role_permissions").select("permissions(code)").eq("role_id", nextProfile.role_id)
              : Promise.resolve({ data: [], error: null }),
            supabase.from("users").select("id, full_name, active, role_id, store_id").eq("store_id", nextProfile.store_id).order("full_name"),
            supabase.from("roles").select("id, name, description").order("name")
          ]);

        if (storeResult.error) throw storeResult.error;
        if (productsResult.error && productsResult.error.code !== "42501") throw productsResult.error;
        if (inventoryResult.error && inventoryResult.error.code !== "42501") throw inventoryResult.error;
        if (salesResult.error && salesResult.error.code !== "42501") throw salesResult.error;
        if (customerResult.error && customerResult.error.code !== "42501") throw customerResult.error;
        if (taxResult.error && taxResult.error.code !== "42501") throw taxResult.error;
        if (permissionResult.error) throw permissionResult.error;
        if (employeeResult.error && employeeResult.error.code !== "42501") throw employeeResult.error;
        if (roleResult.error) throw roleResult.error;

        const quantities = new Map((inventoryResult.data ?? []).map((row: { product_id: string; quantity: number; reorder_level: number }) => [
          row.product_id, { quantity: Number(row.quantity), reorder_level: Number(row.reorder_level) }
        ]));
        const hydratedProducts = ((productsResult.data ?? []) as Omit<Product, "quantity" | "reorder_level">[]).map((product) => ({
          ...product,
          quantity: quantities.get(product.id)?.quantity ?? 0,
          reorder_level: quantities.get(product.id)?.reorder_level ?? 0
        })) as Product[];
        setProducts(hydratedProducts);
        await cacheProducts(hydratedProducts);
        setStoreName(storeResult.data?.name ?? "");
        setSales((salesResult.data ?? []) as SaleSummary[]);
        setCustomers((customerResult.data ?? []) as Customer[]);
        setTaxRate(Number(taxResult.data?.tax_rate ?? 0.05));
        const nextPermissions = new Set<string>();
        for (const row of (permissionResult.data ?? []) as Array<{ permissions: { code: string } | Array<{ code: string }> | null }>) {
          const value = row.permissions;
          if (Array.isArray(value)) value.forEach((permission) => nextPermissions.add(permission.code));
          else if (value) nextPermissions.add(value.code);
        }
        setPermissions(nextPermissions);
        setEmployees((employeeResult.data ?? []) as Employee[]);
        setRoles((roleResult.data ?? []).filter((role: Role) => role.name !== "owner") as Role[]);
        await cacheWorkspace({
          profile: nextProfile,
          storeName: storeResult.data?.name ?? "",
          permissions: [...nextPermissions],
          taxRate: Number(taxResult.data?.tax_rate ?? 0.05)
        });
      }
    } catch (loadError) {
      if (!navigator.onLine) {
        try {
          const cached = await readCachedProducts<Product>();
          const cachedWorkspace = await readCachedWorkspace();
          if (!cachedWorkspace || cachedWorkspace.profile.id !== session.user.id) {
            setError(errorText(loadError));
            return;
          }
          setProducts(cached);
          setProfile(cachedWorkspace.profile);
          setStoreName(cachedWorkspace.storeName);
          setPermissions(new Set(cachedWorkspace.permissions));
          setTaxRate(cachedWorkspace.taxRate);
          setError("");
        } catch (cacheError) {
          setError(errorText(cacheError));
        }
      } else {
        setError(errorText(loadError));
      }
    }
  }, [session]);

  useEffect(() => {
    void loadWorkspace();
  }, [loadWorkspace]);

  const flushQueue = useCallback(async () => {
    if (!supabase || !session?.user || !profile?.store_id || !navigator.onLine) return;
    try {
      const queued = await readQueuedSales();
      setQueuedCount(queued.length);
      for (const sale of queued) {
        if (sale.storeId !== profile.store_id) continue;
        const { error: syncError } = await supabase.rpc("create_sale", {
          p_idempotency_key: sale.idempotencyKey,
          p_sale_type: sale.saleType,
          p_items: sale.items,
          p_payments: sale.payments,
          p_customer_id: sale.customerId,
          p_discount_amount: sale.discountAmount,
          p_cash_received: sale.cashReceived
        });
        if (syncError) {
          setError(`Offline transaction ${sale.idempotencyKey.slice(0, 8)} is still pending: ${syncError.message}`);
          break;
        }
        await removeQueuedSale(sale.idempotencyKey);
        setQueuedCount((count) => Math.max(0, count - 1));
      }
      await loadWorkspace();
    } catch (syncError) {
      setError(errorText(syncError));
    }
  }, [loadWorkspace, profile?.store_id, session]);

  useEffect(() => {
    void flushQueue();
    window.addEventListener("online", flushQueue);
    return () => window.removeEventListener("online", flushQueue);
  }, [flushQueue]);

  const subtotal = useMemo(() => products.reduce((sum, product) => {
    const quantity = cart[product.id] ?? 0;
    const price = saleType === "wholesale" ? product.wholesale_price : product.retail_price;
    return sum + price * quantity;
  }, 0), [cart, products, saleType]);
  const taxableSubtotal = useMemo(() => products.reduce((sum, product) => {
    const quantity = cart[product.id] ?? 0;
    const price = saleType === "wholesale" ? product.wholesale_price : product.retail_price;
    return sum + (product.taxable ? price * quantity : 0);
  }, 0), [cart, products, saleType]);
  const discountAmount = Math.max(0, Number(discount) || 0);
  const allocatedTaxDiscount = subtotal > 0 ? discountAmount * (taxableSubtotal / subtotal) : 0;
  const taxAmount = Math.round(Math.max(0, taxableSubtotal - allocatedTaxDiscount) * taxRate * 100) / 100;
  const total = Math.max(0, subtotal - discountAmount) + taxAmount;
  const cashTendered = payments.reduce((sum, payment) => sum + (payment.method === "cash" ? Number(payment.amount) || 0 : 0), 0);
  const otherTendered = payments.reduce((sum, payment) => sum + (payment.method === "cash" ? 0 : Number(payment.amount) || 0), 0);
  const change = Math.max(0, cashTendered - Math.max(0, total - otherTendered));
  const currency = "MMK";

  const filteredProducts = useMemo(() => {
    const query = search.trim().toLocaleLowerCase();
    if (!query) return products;
    return products.filter((product) =>
      [product.name, product.sku, product.barcode ?? ""].some((value) => value.toLocaleLowerCase().includes(query))
    );
  }, [products, search]);

  async function signIn(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase) return;
    setBusy(true);
    setError("");
    const form = new FormData(event.currentTarget);
    const { error: signInError } = await supabase.auth.signInWithPassword({
      email: String(form.get("email") ?? ""),
      password: String(form.get("password") ?? "")
    });
    if (signInError) setError(signInError.message);
    setBusy(false);
  }

  async function signOut() {
    if (!supabase) return;
    const { error: signOutError } = await supabase.auth.signOut();
    if (signOutError) setError(signOutError.message);
  }

  function addToCart(product: Product) {
    if ((cart[product.id] ?? 0) >= product.quantity) {
      setError(`${product.name}: ${t("lowStock")}`);
      return;
    }
    setCart((current) => ({ ...current, [product.id]: (current[product.id] ?? 0) + 1 }));
    setSearch("");
    searchRef.current?.focus();
    setError("");
  }

  async function checkout() {
    if (!supabase || !profile?.store_id || !session?.user) return;
    if (!permissions.has("sales.create")) {
      setError(t("permission"));
      return;
    }
    const lines = products.filter((product) => (cart[product.id] ?? 0) > 0)
      .map((product) => ({ product_id: product.id, quantity: cart[product.id] }));
    if (!lines.length) return;
    if (discountAmount > 0 && !permissions.has("sales.discount")) {
      setError(t("discountPermission"));
      return;
    }
    if (payments.some((payment) => Number(payment.amount) < 0)) {
      setError(t("paymentNegative"));
      return;
    }
    let remainingDue = total;
    const enteredPayments = payments
      .map((payment) => ({ method: payment.method, amount: Number(payment.amount) || 0 }))
      .filter((payment) => payment.amount > 0);
    const nonCashPayments = enteredPayments.filter((payment) => payment.method !== "cash");
    const nonCashTotal = nonCashPayments.reduce((sum, payment) => sum + payment.amount, 0);
    if (nonCashTotal > total) {
      setError(t("paymentExceeds"));
      return;
    }
    remainingDue = Math.max(0, total - nonCashTotal);
    const appliedCash = Math.min(cashTendered, remainingDue);
    const normalizedPayments = [
      ...nonCashPayments,
      ...(appliedCash > 0 ? [{ method: "cash" as const, amount: appliedCash }] : [])
    ];
    if (normalizedPayments.reduce((sum, payment) => sum + payment.amount, 0) < total &&
      !(customerId && permissions.has("customers.credit"))) {
      setError(t("paymentShort"));
      return;
    }
    if (normalizedPayments.length === 0 && !(customerId && permissions.has("customers.credit"))) {
      setError(t("paymentRequired"));
      return;
    }
    setBusy(true);
    setError("");
    const queuedSale: QueuedSale = {
      idempotencyKey: crypto.randomUUID(),
      storeId: profile.store_id,
      saleType,
      customerId: customerId || null,
      discountAmount,
      cashReceived: cashTendered,
      items: lines,
      payments: normalizedPayments,
      createdAt: new Date().toISOString()
    };
    try {
      if (!navigator.onLine) {
        const reservedProducts = await queueSaleWithStockReservation<Product>(queuedSale, lines);
        const reservedById = new Map(reservedProducts.map((product) => [product.id, product]));
        setProducts((current) => current.map((product) => reservedById.get(product.id) ?? product));
        setQueuedCount((count) => count + 1);
        setMessage(t("pendingOffline"));
        setCart({});
        setPayments([{ method: "cash", amount: "" }]);
        setDiscount("0");
        setCustomerId("");
        return;
      }
      const { data, error: saleError } = await supabase.rpc("create_sale", {
        p_idempotency_key: queuedSale.idempotencyKey,
        p_sale_type: queuedSale.saleType,
        p_items: queuedSale.items,
        p_payments: queuedSale.payments,
        p_customer_id: queuedSale.customerId,
        p_discount_amount: queuedSale.discountAmount,
        p_cash_received: queuedSale.cashReceived
      });
      if (saleError) throw saleError;
      const result = data as { transaction_no: string; total: number; tax: number; tax_amount?: number; change?: number };
      setReceipt({
        number: result.transaction_no,
        total: Number(result.total),
        tax: Number(result.tax ?? result.tax_amount ?? taxAmount),
        change: Number(result.change ?? change),
        at: new Date().toLocaleString(),
        items: lines.map((line) => {
          const product = products.find((candidate) => candidate.id === line.product_id)!;
          const unitPrice = saleType === "wholesale" ? product.wholesale_price : product.retail_price;
          return {
            name: product.name,
            sku: product.sku,
            quantity: line.quantity,
            unitPrice,
            total: Math.round(unitPrice * line.quantity * 100) / 100
          };
        }),
        payments: normalizedPayments
      });
      setMessage(t("sold"));
      setCart({});
      setPayments([{ method: "cash", amount: "" }]);
      setDiscount("0");
      setCustomerId("");
      await loadWorkspace();
    } catch (checkoutError) {
      setError(errorText(checkoutError));
    } finally {
      setBusy(false);
    }
  }

  async function saveProduct(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !profile?.store_id) return;
    if (!permissions.has("products.manage")) {
      setError(t("permission"));
      return;
    }
    const form = new FormData(event.currentTarget);
    const product = {
      p_product_id: productForm?.id ?? null,
      p_name: String(form.get("name") ?? "").trim(),
      p_sku: String(form.get("sku") ?? "").trim(),
      p_barcode: String(form.get("barcode") ?? "").trim() || null,
      p_cost_price: Number(form.get("cost_price")),
      p_retail_price: Number(form.get("retail_price")),
      p_wholesale_price: Number(form.get("wholesale_price")),
      p_wholesale_min_qty: Number(form.get("wholesale_min_qty")),
      p_taxable: form.get("taxable") === "on"
    };
    setBusy(true);
    setError("");
    try {
      const { error: saveError } = await supabase.rpc("save_product", product);
      if (saveError) throw saveError;
      setProductForm(null);
      setMessage(t("save"));
      await loadWorkspace();
    } catch (saveError) {
      setError(errorText(saveError));
    } finally {
      setBusy(false);
    }
  }

  async function saveCustomer(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !profile?.store_id || !permissions.has("customers.manage")) {
      setError(t("permission"));
      return;
    }
    const form = new FormData(event.currentTarget);
    const customer = {
      store_id: profile.store_id,
      name: String(form.get("name") ?? "").trim(),
      phone: String(form.get("phone") ?? "").trim(),
      email: String(form.get("email") ?? "").trim(),
      tier: String(form.get("tier") ?? "retail") as Customer["tier"],
      credit_limit: Number(form.get("credit_limit"))
    };
    setBusy(true);
    setError("");
    try {
      const request = customerForm?.id
        ? supabase.from("customers").update(customer).eq("id", customerForm.id).eq("store_id", profile.store_id)
        : supabase.from("customers").insert(customer);
      const { error: customerError } = await request;
      if (customerError) throw customerError;
      setCustomerForm(null);
      setMessage(t("save"));
      await loadWorkspace();
    } catch (saveError) {
      setError(errorText(saveError));
    } finally {
      setBusy(false);
    }
  }

  async function saveEmployee(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !permissions.has("users.manage") || !employeeForm) {
      setError(t("permission"));
      return;
    }
    const form = new FormData(event.currentTarget);
    const userId = String(form.get("user_id") ?? "").trim();
    const fullName = String(form.get("full_name") ?? "").trim();
    const roleId = String(form.get("role_id") ?? "");
    setBusy(true);
    setError("");
    const { error: employeeError } = await supabase.rpc("assign_employee", {
      p_user_id: userId,
      p_full_name: fullName,
      p_role_id: roleId
    });
    if (employeeError) setError(employeeError.message);
    else {
      setEmployeeForm(null);
      setMessage(t("save"));
      await loadWorkspace();
    }
    setBusy(false);
  }

  async function showCustomerHistory(customer: Customer) {
    if (!supabase) return;
    setSelectedCustomer(customer);
    setError("");
    const { data, error: historyError } = await supabase
      .from("sales")
      .select("id, transaction_no, total, tax_amount, subtotal, discount_amount, currency_code, created_at, status")
      .eq("customer_id", customer.id)
      .order("created_at", { ascending: false })
      .limit(50);
    if (historyError) setError(historyError.message);
    else setCustomerSales((data ?? []) as SaleSummary[]);
  }

  async function openRefund(sale: SaleSummary) {
    if (!supabase || !permissions.has("sales.refund")) {
      setError(t("permission"));
      return;
    }
    setBusy(true);
    setError("");
    const { data, error: refundError } = await supabase.rpc("get_refundable_items", { p_sale_id: sale.id });
    if (refundError) {
      setError(refundError.message);
    } else {
      const rows = (data ?? []) as Omit<RefundLine, "refund_quantity">[];
      setRefundTarget(sale);
      setRefundLines(rows.map((line) => ({ ...line, refund_quantity: "0" })));
      setRefundReason("");
      setRefundMethod("cash");
    }
    setBusy(false);
  }

  async function submitRefund(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !refundTarget) return;
    const items = refundLines
      .filter((line) => Number(line.refund_quantity) > 0)
      .map((line) => ({ sale_item_id: line.sale_item_id, quantity: Number(line.refund_quantity) }));
    if (!refundReason.trim()) {
      setError(t("refundReason"));
      return;
    }
    if (items.length === 0) {
      setError(t("invalidQuantity"));
      return;
    }
    setBusy(true);
    setError("");
    const { data, error: refundError } = await supabase.rpc("refund_sale", {
      p_sale_id: refundTarget.id,
      p_items: items,
      p_reason: refundReason.trim(),
      p_payment_method: refundMethod
    });
    if (refundError) {
      setError(refundError.message);
    } else {
      const result = data as { refund_number: string; amount: number };
      setMessage(`${t("refund")} ${result.refund_number} · ${money(Number(result.amount), currency)}`);
      setRefundTarget(null);
      await loadWorkspace();
    }
    setBusy(false);
  }

  async function adjustStock(product: Product) {
    if (!supabase || !window.confirm(`${product.name}: ${t("adjustStock")}`)) return;
    const entry = window.prompt(t("adjustPrompt"), "1");
    if (entry === null) return;
    const delta = Number(entry);
    if (!Number.isFinite(delta) || delta === 0) {
      setError(t("invalidQuantity"));
      return;
    }
    setBusy(true);
    setError("");
    const { error: adjustError } = await supabase.rpc("adjust_stock", {
      p_product_id: product.id,
      p_quantity_delta: delta,
      p_note: "Manual adjustment"
    });
    if (adjustError) setError(adjustError.message);
    else {
      setMessage(t("inventoryAdjusted"));
      await loadWorkspace();
    }
    setBusy(false);
  }

  async function saveTaxRate(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabase || !profile?.store_id || !permissions.has("settings.manage")) {
      setError(t("permission"));
      return;
    }
    const form = new FormData(event.currentTarget);
    const rate = Number(form.get("tax_rate"));
    const { error: taxError } = await supabase.from("tax_settings").upsert({
      store_id: profile.store_id,
      tax_rate: rate,
      currency_code: currency,
      updated_at: new Date().toISOString()
    });
    if (taxError) setError(taxError.message);
    else {
      setTaxRate(rate);
      setMessage(t("save"));
    }
  }

  const setLanguageFromSelect = (value: string) => {
    if (value === "my" || value === "zh" || value === "en") setLanguage(value);
  };

  if (!isSupabaseConfigured) {
    return <SetupScreen language={language} onLanguage={setLanguageFromSelect} t={t} />;
  }
  if (loading) return <div className="loading-screen">{t("loading")}</div>;
  if (!session) {
    return (
      <main className="auth-page">
        <div className="auth-card">
          <LanguageSelect language={language} onChange={setLanguageFromSelect} t={t} />
          <BrandMark />
          <p className="eyebrow">{t("subtitle")}</p>
          <h1>{t("signIn")}</h1>
          <p className="muted">{t("signInHelp")}</p>
          <form onSubmit={signIn} className="form-stack">
            <label>{t("email")}<input name="email" type="email" autoComplete="username" required /></label>
            <label>{t("password")}<input name="password" type="password" autoComplete="current-password" required /></label>
            <button className="primary full" disabled={busy}>{busy ? t("working") : t("signIn")}</button>
          </form>
          {error && <p className="alert error">{error}</p>}
        </div>
      </main>
    );
  }
  if (!profile?.store_id) {
    return (
      <main className="auth-page">
        <div className="auth-card">
          <BrandMark />
          <p className="alert">{t("noStore")}</p>
          <button className="secondary full" onClick={signOut}>{t("signOut")}</button>
          {error && <p className="alert error">{error}</p>}
        </div>
      </main>
    );
  }

  const todaySales = sales.filter((sale) => new Date(sale.created_at).toDateString() === new Date().toDateString());
  const todayTotal = todaySales.reduce((sum, sale) => sum + Number(sale.total), 0);

  return (
    <div className="app-shell">
      <aside className="sidebar">
        <BrandMark />
        <div className="store-label">{storeName || t("subtitle")}</div>
        <nav className="main-nav" aria-label="Main navigation">
          <NavButton active={view === "overview"} onClick={() => setView("overview")} label={t("overview")} icon="▦" />
          <NavButton active={view === "pos"} onClick={() => setView("pos")} label={t("pos")} icon="▣" />
          <NavButton active={view === "products"} onClick={() => setView("products")} label={t("products")} icon="◫" />
          <NavButton active={view === "inventory"} onClick={() => setView("inventory")} label={t("inventory")} icon="▤" />
          <NavButton active={view === "sales"} onClick={() => setView("sales")} label={t("sales")} icon="↗" />
          <NavButton active={view === "customers"} onClick={() => setView("customers")} label={t("customers")} icon="♙" />
          <NavButton active={view === "employees"} onClick={() => setView("employees")} label={t("employees")} icon="♟" />
          <NavButton active={view === "settings"} onClick={() => setView("settings")} label={t("settings")} icon="⚙" />
        </nav>
        <div className="sidebar-bottom">
          <span className={`connection ${online ? "is-online" : "is-offline"}`}>
            <i />{online ? t("online") : t("offline")}
          </span>
          <LanguageSelect language={language} onChange={setLanguageFromSelect} t={t} />
          <button className="signout" onClick={signOut}>{t("signOut")}</button>
        </div>
      </aside>

      <main className="main-content">
        <header className="topbar">
          <div>
            <p className="eyebrow">{storeName || t("subtitle")}</p>
            <h1>{t(view)}</h1>
          </div>
          <div className="topbar-status">
            {queuedCount > 0 && <span className="queue-badge">{queuedCount} {t("queued")}</span>}
            <span className={`connection ${online ? "is-online" : "is-offline"}`}><i />{online ? t("online") : t("offline")}</span>
            <span className="avatar">{(profile.full_name || session.user.email || "U").slice(0, 1).toUpperCase()}</span>
          </div>
        </header>
        {error && <div className="alert error" role="alert">{error}</div>}
        {message && <div className="alert success" role="status">{message}<button aria-label="Dismiss" onClick={() => setMessage("")}>×</button></div>}

        {view === "pos" && (
          <div className="pos-layout">
            <section className="catalog-panel">
              <div className="catalog-toolbar">
                <input
                  ref={searchRef}
                  value={search}
                  onChange={(event) => setSearch(event.target.value)}
                  onKeyDown={(event) => {
                    if (event.key === "Enter" && filteredProducts.length === 1) addToCart(filteredProducts[0]);
                  }}
                  placeholder={t("search")}
                  aria-label={t("search")}
                  autoFocus
                />
                <div className="segmented" role="group" aria-label="Sale type">
                  <button className={saleType === "retail" ? "selected" : ""} onClick={() => setSaleType("retail")}>{t("retailSale")}</button>
                  <button className={saleType === "wholesale" ? "selected" : ""} onClick={() => setSaleType("wholesale")}>{t("wholesaleSale")}</button>
                </div>
              </div>
              <div className="product-grid">
                {filteredProducts.map((product) => (
                  <button key={product.id} className="product-card" onClick={() => addToCart(product)} disabled={product.quantity <= 0}>
                    <span className="product-initial">{product.name.slice(0, 1).toUpperCase()}</span>
                    <strong>{product.name}</strong>
                    <span className="muted">{product.sku}</span>
                    <span className="product-card-bottom">
                      <strong>{money(saleType === "wholesale" ? product.wholesale_price : product.retail_price, currency)}</strong>
                      <small>{t("stock")}: {product.quantity}</small>
                    </span>
                  </button>
                ))}
                {filteredProducts.length === 0 && <div className="empty-state">{t("emptyProducts")}</div>}
              </div>
            </section>

            <section className="checkout-panel">
              <div className="panel-heading">
                <div><p className="eyebrow">{t("pos")}</p><h2>{t("cart")}</h2></div>
                <span className="cart-count">{Object.keys(cart).length}</span>
              </div>
              <div className="cart-lines">
                {products.filter((product) => (cart[product.id] ?? 0) > 0).map((product) => {
                  const quantity = cart[product.id];
                  const unitPrice = saleType === "wholesale" ? product.wholesale_price : product.retail_price;
                  return (
                    <div className="cart-line" key={product.id}>
                      <div className="cart-line-info">
                        <strong>{product.name}</strong><small>{money(unitPrice, currency)} · {product.sku}</small>
                      </div>
                      <div className="quantity-control">
                        <button aria-label={`${t("quantity")} −`} onClick={() => setCart((current) => ({ ...current, [product.id]: Math.max(0, quantity - 1) }))}>−</button>
                        <span>{quantity}</span>
                        <button aria-label={`${t("quantity")} +`} onClick={() => {
                          if (quantity >= product.quantity) return;
                          setCart((current) => ({ ...current, [product.id]: quantity + 1 }));
                        }}>+</button>
                      </div>
                      <button className="icon-button danger-text" aria-label={t("remove")} onClick={() => setCart((current) => ({ ...current, [product.id]: 0 }))}>×</button>
                    </div>
                  );
                })}
                {Object.values(cart).every((quantity) => quantity === 0) && <div className="empty-cart">{t("emptyCart")}</div>}
              </div>
              <div className="checkout-details">
                <label>{t("customer")}
                  <select value={customerId} onChange={(event) => setCustomerId(event.target.value)}>
                    <option value="">{t("noCustomer")}</option>
                    {customers.map((customer) => <option key={customer.id} value={customer.id}>{customer.name}{customer.phone ? ` · ${customer.phone}` : ""}</option>)}
                  </select>
                </label>
                <label>{t("discount")}
                  <input type="number" min="0" step="1" value={discount} onChange={(event) => setDiscount(event.target.value)} />
                </label>
                <div className="totals">
                  <div><span>{t("subtotal")}</span><strong>{money(subtotal, currency)}</strong></div>
                  <div><span>{t("discount")}</span><strong>−{money(discountAmount, currency)}</strong></div>
                  <div><span>{t("tax")} ({(taxRate * 100).toFixed(0)}%)</span><strong>{money(taxAmount, currency)}</strong></div>
                  <div className="grand-total"><span>{t("total")}</span><strong>{money(total, currency)}</strong></div>
                </div>
                <div className="payment-title">{t("payment")}</div>
                {payments.map((payment, index) => (
                  <div className="payment-row" key={index}>
                    <select aria-label={t("method")} value={payment.method} onChange={(event) => setPayments((current) => current.map((item, i) => i === index ? { ...item, method: event.target.value as PaymentMethod } : item))}>
                      {paymentMethods.map((method) => <option key={method} value={method}>{t(method === "mobile_money" ? "mobileMoney" : method)}</option>)}
                    </select>
                    <input aria-label={t("amount")} type="number" min="0" step="1" value={payment.amount} placeholder="0" onChange={(event) => setPayments((current) => current.map((item, i) => i === index ? { ...item, amount: event.target.value } : item))} />
                    {payments.length > 1 && <button className="icon-button" aria-label={t("remove")} onClick={() => setPayments((current) => current.filter((_, i) => i !== index))}>×</button>}
                  </div>
                ))}
                <button className="text-button" onClick={() => setPayments((current) => [...current, { method: "card", amount: "" }])}>＋ {t("addPayment")}</button>
                {change > 0 && <div className="change-row"><span>{t("change")}</span><strong>{money(change, currency)}</strong></div>}
                <button className="primary checkout-button" disabled={busy || subtotal <= 0} onClick={() => void checkout()}>
                  {busy ? t("working") : `${t("checkout")} · ${money(total, currency)}`}
                </button>
              </div>
            </section>
          </div>
        )}

        {view === "overview" && (
          <div className="dashboard-grid">
            <MetricCard title={t("todaySales")} value={money(todayTotal, currency)} note={`${todaySales.length} ${t("transactions")}`} />
            <MetricCard title={t("productsCount")} value={String(products.length)} note={`${products.filter((product) => product.quantity <= product.reorder_level).length} ${t("lowStock")}`} />
            <MetricCard title={t("recentSales")} value={String(sales.length)} note={storeName} />
            <section className="surface wide-card">
              <div className="panel-heading"><h2>{t("recentSales")}</h2><button className="text-button" onClick={() => setView("sales")}>{t("sales")} →</button></div>
              <SalesTable sales={sales.slice(0, 8)} currency={currency} t={t} />
            </section>
          </div>
        )}

        {view === "products" && (
          <section className="surface">
            <div className="panel-heading">
              <div><h2>{t("products")}</h2><p className="muted">{products.length} {t("productsCount")}</p></div>
              {permissions.has("products.manage") && <button className="primary" onClick={() => setProductForm(emptyProduct)}>{t("add")}</button>}
            </div>
            <div className="table-scroll"><table><thead><tr><th>{t("name")}</th><th>{t("sku")}</th><th>{t("barcode")}</th><th>{t("cost")}</th><th>{t("retail")}</th><th>{t("wholesale")}</th><th>{t("stock")}</th><th /></tr></thead>
              <tbody>{products.map((product) => <tr key={product.id}>
                <td><strong>{product.name}</strong></td><td>{product.sku}</td><td>{product.barcode || "—"}</td>
                <td>{money(product.cost_price, currency)}</td><td>{money(product.retail_price, currency)}</td><td>{money(product.wholesale_price, currency)}</td>
                <td><span className={product.quantity <= product.reorder_level ? "stock-low" : ""}>{product.quantity}</span></td>
                <td className="table-actions">
                  {permissions.has("products.manage") && <button className="text-button" onClick={() => setProductForm({
                    id: product.id, name: product.name, sku: product.sku, barcode: product.barcode ?? "",
                    cost_price: String(product.cost_price), retail_price: String(product.retail_price),
                    wholesale_price: String(product.wholesale_price), wholesale_min_qty: String(product.wholesale_min_qty), taxable: product.taxable
                  })}>{t("edit")}</button>}
                </td>
              </tr>)}</tbody>
            </table></div>
          </section>
        )}

        {view === "inventory" && (
          <section className="surface">
            <div className="panel-heading"><div><h2>{t("inventory")}</h2><p className="muted">{t("lowStock")}: {products.filter((product) => product.quantity <= product.reorder_level).length}</p></div></div>
            <div className="table-scroll"><table><thead><tr><th>{t("name")}</th><th>{t("sku")}</th><th>{t("stock")}</th><th>{t("lowStock")}</th><th /></tr></thead>
              <tbody>{products.map((product) => <tr key={product.id}>
                <td><strong>{product.name}</strong></td><td>{product.sku}</td>
                <td className={product.quantity <= product.reorder_level ? "stock-low" : ""}>{product.quantity}</td><td>{product.reorder_level}</td>
                <td>{permissions.has("inventory.manage") && <button className="secondary compact" disabled={busy} onClick={() => void adjustStock(product)}>{t("edit")}</button>}</td>
              </tr>)}</tbody>
            </table></div>
          </section>
        )}

        {view === "sales" && (
          <section className="surface"><div className="panel-heading"><div><h2>{t("recentSales")}</h2><p className="muted">{sales.length} {t("transactions")}</p></div></div>
            <SalesTable sales={sales} currency={currency} t={t} canRefund={permissions.has("sales.refund")} onRefund={(sale) => void openRefund(sale)} />
          </section>
        )}

        {view === "customers" && (
          <section className="surface">
            <div className="panel-heading">
              <div><h2>{t("customers")}</h2><p className="muted">{customers.length}</p></div>
              {permissions.has("customers.manage") && <button className="primary" onClick={() => setCustomerForm({
                name: "", phone: "", email: "", tier: "retail", credit_limit: "0"
              })}>{t("add")}</button>}
            </div>
            <div className="table-scroll"><table><thead><tr>
              <th>{t("name")}</th><th>{t("email")}</th><th>{t("tier")}</th><th>{t("creditLimit")}</th>
              <th>{t("balance")}</th><th>{t("loyaltyPoints")}</th><th />
            </tr></thead><tbody>{customers.map((customer) => <tr key={customer.id}>
              <td><strong>{customer.name}</strong><small className="table-date">{customer.phone || "—"}</small></td>
              <td>{customer.email || "—"}</td>
              <td>{t(customer.tier === "wholesale" ? "wholesaleTier" : customer.tier === "vip" ? "vipTier" : "retailTier")}</td>
              <td>{money(Number(customer.credit_limit), currency)}</td>
              <td>{money(Number(customer.balance), currency)}</td>
              <td>{Number(customer.loyalty_points).toLocaleString()}</td>
              <td className="table-actions">
                <button className="text-button" onClick={() => void showCustomerHistory(customer)}>{t("customerHistory")}</button>
                {permissions.has("customers.manage") && <button className="text-button" onClick={() => setCustomerForm({
                  id: customer.id, name: customer.name, phone: customer.phone, email: customer.email,
                  tier: customer.tier, credit_limit: String(customer.credit_limit)
                })}>{t("edit")}</button>}
              </td>
            </tr>)}</tbody></table></div>
            {selectedCustomer && <div className="customer-history">
              <div className="panel-heading"><h2>{selectedCustomer.name} · {t("customerHistory")}</h2><button className="icon-button" onClick={() => setSelectedCustomer(null)}>×</button></div>
              <SalesTable sales={customerSales} currency={currency} t={t} />
            </div>}
          </section>
        )}

        {view === "employees" && (
          <section className="surface">
            <div className="panel-heading">
              <div><h2>{t("employees")}</h2><p className="muted">{employees.length}</p></div>
              {permissions.has("users.manage") && <button className="primary" onClick={() => setEmployeeForm({ userId: "", name: "", roleId: roles[0]?.id ?? "" })}>{t("addEmployee")}</button>}
            </div>
            <div className="table-scroll"><table><thead><tr><th>{t("fullName")}</th><th>{t("tier")}</th><th>{t("active")}</th></tr></thead>
              <tbody>{employees.map((employee) => {
                const role = roles.find((item) => item.id === employee.role_id);
                return <tr key={employee.id}><td><strong>{employee.full_name || employee.id}</strong><small className="table-date">{employee.id}</small></td><td>{role?.name ?? "—"}</td><td>{employee.active ? t("active") : "—"}</td></tr>;
              })}</tbody>
            </table></div>
          </section>
        )}

        {view === "settings" && (
          <section className="surface settings-card">
            <div className="panel-heading"><div><h2>{t("settings")}</h2><p className="muted">{storeName}</p></div></div>
            <form onSubmit={saveTaxRate} className="form-stack narrow-form">
              <label>{t("tax")}
                <select name="tax_rate" value={String(taxRate)} onChange={(event) => setTaxRate(Number(event.target.value))} disabled={!permissions.has("settings.manage")}>
                  <option value="0.05">5%</option><option value="0">0% — tax exempt</option>
                </select>
              </label>
              {permissions.has("settings.manage") && <button className="primary">{t("save")}</button>}
              {!permissions.has("settings.manage") && <p className="muted">{t("permission")}</p>}
            </form>
          </section>
        )}
      </main>

      {productForm && (
        <div className="modal-backdrop" role="presentation" onMouseDown={(event) => {
          if (event.target === event.currentTarget) setProductForm(null);
        }}>
          <div className="modal" role="dialog" aria-modal="true" aria-labelledby="product-dialog-title">
            <div className="panel-heading"><h2 id="product-dialog-title">{productForm.id ? t("edit") : t("add")}</h2><button className="icon-button" onClick={() => setProductForm(null)}>×</button></div>
            <form onSubmit={(event) => void saveProduct(event)} className="form-stack">
              <label>{t("name")}<input name="name" defaultValue={productForm.name} required /></label>
              <div className="form-columns">
                <label>{t("sku")}<input name="sku" defaultValue={productForm.sku} required /></label>
                <label>{t("barcode")}<input name="barcode" defaultValue={productForm.barcode} /></label>
              </div>
              <div className="form-columns">
                <label>{t("cost")}<input name="cost_price" type="number" min="0" step="0.01" defaultValue={productForm.cost_price} required /></label>
                <label>{t("retail")}<input name="retail_price" type="number" min="0" step="0.01" defaultValue={productForm.retail_price} required /></label>
              </div>
              <div className="form-columns">
                <label>{t("wholesale")}<input name="wholesale_price" type="number" min="0" step="0.01" defaultValue={productForm.wholesale_price} required /></label>
                <label>{t("quantity")}<input name="wholesale_min_qty" type="number" min="0.001" step="0.001" defaultValue={productForm.wholesale_min_qty} required /></label>
              </div>
              <label className="checkbox-label"><input name="taxable" type="checkbox" defaultChecked={productForm.taxable} />{t("taxable")}</label>
              <div className="modal-actions"><button type="button" className="secondary" onClick={() => setProductForm(null)}>{t("cancel")}</button><button className="primary" disabled={busy}>{busy ? t("working") : t("save")}</button></div>
            </form>
          </div>
        </div>
      )}

      {customerForm && (
        <div className="modal-backdrop" role="presentation" onMouseDown={(event) => {
          if (event.target === event.currentTarget) setCustomerForm(null);
        }}>
          <div className="modal" role="dialog" aria-modal="true" aria-labelledby="customer-dialog-title">
            <div className="panel-heading"><h2 id="customer-dialog-title">{customerForm.id ? t("edit") : t("add")}</h2><button className="icon-button" onClick={() => setCustomerForm(null)}>×</button></div>
            <form onSubmit={(event) => void saveCustomer(event)} className="form-stack">
              <label>{t("name")}<input name="name" defaultValue={customerForm.name} required /></label>
              <label>{t("phone")}<input name="phone" type="tel" defaultValue={customerForm.phone} /></label>
              <label>{t("email")}<input name="email" type="email" defaultValue={customerForm.email} /></label>
              <label>{t("tier")}<select name="tier" defaultValue={customerForm.tier}>
                <option value="retail">{t("retailTier")}</option><option value="wholesale">{t("wholesaleTier")}</option><option value="vip">{t("vipTier")}</option>
              </select></label>
              <label>{t("creditLimit")}<input name="credit_limit" type="number" min="0" step="0.01" defaultValue={customerForm.credit_limit} required /></label>
              <div className="modal-actions"><button type="button" className="secondary" onClick={() => setCustomerForm(null)}>{t("cancel")}</button><button className="primary" disabled={busy}>{busy ? t("working") : t("save")}</button></div>
            </form>
          </div>
        </div>
      )}

      {employeeForm && (
        <div className="modal-backdrop" role="presentation" onMouseDown={(event) => {
          if (event.target === event.currentTarget) setEmployeeForm(null);
        }}>
          <div className="modal" role="dialog" aria-modal="true" aria-labelledby="employee-dialog-title">
            <div className="panel-heading"><h2 id="employee-dialog-title">{t("addEmployee")}</h2><button className="icon-button" onClick={() => setEmployeeForm(null)}>×</button></div>
            <form onSubmit={(event) => void saveEmployee(event)} className="form-stack">
              <label>{t("userId")}<input name="user_id" defaultValue={employeeForm.userId} required /></label>
              <label>{t("fullName")}<input name="full_name" defaultValue={employeeForm.name} required /></label>
              <label>{t("role")}<select name="role_id" defaultValue={employeeForm.roleId}>
                {roles.filter((role) => role.name !== "owner").map((role) => <option key={role.id} value={role.id}>{role.name}</option>)}
              </select></label>
              <div className="modal-actions"><button type="button" className="secondary" onClick={() => setEmployeeForm(null)}>{t("cancel")}</button><button className="primary" disabled={busy}>{busy ? t("working") : t("save")}</button></div>
            </form>
          </div>
        </div>
      )}

      {refundTarget && (
        <div className="modal-backdrop" role="presentation" onMouseDown={(event) => {
          if (event.target === event.currentTarget) setRefundTarget(null);
        }}>
          <div className="modal" role="dialog" aria-modal="true" aria-labelledby="refund-dialog-title">
            <div className="panel-heading"><div><h2 id="refund-dialog-title">{t("refund")} · {refundTarget.transaction_no}</h2><p className="muted">{money(Number(refundTarget.total), currency)}</p></div><button className="icon-button" onClick={() => setRefundTarget(null)}>×</button></div>
            <form onSubmit={(event) => void submitRefund(event)} className="form-stack">
              <div className="table-scroll"><table><thead><tr><th>{t("name")}</th><th>{t("quantity")}</th><th>{t("refund")}</th></tr></thead>
                <tbody>{refundLines.map((line) => <tr key={line.sale_item_id}>
                  <td>{line.product_name}<small className="table-date">{line.sku} · {money(Number(line.unit_price), currency)}</small></td>
                  <td>{line.remaining_quantity}</td>
                  <td><input aria-label={`${t("refund")} ${line.product_name}`} type="number" min="0" max={line.remaining_quantity} step="0.001" value={line.refund_quantity} disabled={line.remaining_quantity <= 0} onChange={(event) => setRefundLines((current) => current.map((item) => item.sale_item_id === line.sale_item_id ? { ...item, refund_quantity: event.target.value } : item))} /></td>
                </tr>)}</tbody>
              </table></div>
              <label>{t("refundReason")}<input value={refundReason} onChange={(event) => setRefundReason(event.target.value)} required /></label>
              <label>{t("refundMethod")}<select value={refundMethod} onChange={(event) => setRefundMethod(event.target.value as typeof refundMethod)}>
                <option value="cash">{t("cash")}</option><option value="card">{t("card")}</option><option value="mobile_money">{t("mobileMoney")}</option><option value="credit">{t("credit")}</option>
              </select></label>
              <div className="modal-actions"><button type="button" className="secondary" onClick={() => setRefundTarget(null)}>{t("cancel")}</button><button className="primary" disabled={busy}>{busy ? t("working") : t("refund")}</button></div>
            </form>
          </div>
        </div>
      )}

      {receipt && (
        <div className="modal-backdrop" role="presentation" onMouseDown={(event) => {
          if (event.target === event.currentTarget) setReceipt(null);
        }}>
          <div className="modal receipt-modal" role="dialog" aria-modal="true" aria-labelledby="receipt-title">
            <div className="receipt-print">
              <BrandMark />
              <h2 id="receipt-title">{t("receipt")}</h2>
              <p>{storeName}</p><p>{receipt.number}</p><p>{receipt.at}</p>
              <hr />
              {receipt.items.map((item) => <div className="receipt-item" key={`${item.sku}-${item.name}`}><span>{item.name} × {item.quantity}</span><strong>{money(item.total, currency)}</strong></div>)}
              <hr />
              {receipt.payments.map((payment, index) => <div key={`${payment.method}-${index}`}><span>{t(payment.method === "mobile_money" ? "mobileMoney" : payment.method)}</span><strong>{money(payment.amount, currency)}</strong></div>)}
              <div><span>{t("tax")}</span><strong>{money(receipt.tax, currency)}</strong></div>
              <div className="grand-total"><span>{t("total")}</span><strong>{money(receipt.total, currency)}</strong></div>
              <div><span>{t("change")}</span><strong>{money(receipt.change, currency)}</strong></div>
              <p className="muted">{t("thankYou")}</p>
            </div>
            <div className="modal-actions no-print"><button className="secondary" onClick={() => setReceipt(null)}>{t("cancel")}</button><button className="primary" onClick={() => window.print()}>{t("print")}</button></div>
          </div>
        </div>
      )}
    </div>
  );
}

function SetupScreen({ language, onLanguage, t }: { language: Language; onLanguage: (value: string) => void; t: (key: MessageKey) => string }) {
  return (
    <main className="auth-page">
      <div className="auth-card setup-card">
        <LanguageSelect language={language} onChange={onLanguage} t={t} />
        <BrandMark />
        <p className="eyebrow">{t("subtitle")}</p>
        <h1>{t("configure")}</h1>
        <p className="muted">{t("configureHint")}</p>
        <pre>VITE_SUPABASE_URL=https://your-project.supabase.co{"\n"}VITE_SUPABASE_ANON_KEY=your-public-anon-key</pre>
        <p className="small-note">{t("setupAdmin")}</p>
      </div>
    </main>
  );
}

function BrandMark() {
  return <div className="brand-mark"><span className="brand-symbol">B</span><div><strong>BU CHAY MARKT</strong><small>MSRC · v8.0</small></div></div>;
}

function LanguageSelect({ language, onChange, t }: { language: Language; onChange: (value: string) => void; t: (key: MessageKey) => string }) {
  return (
    <label className="language-select">
      <span>{t("language")}</span>
      <select value={language} onChange={(event) => onChange(event.target.value)} aria-label={t("language")}>
        <option value="en">English</option><option value="my">မြန်မာ</option><option value="zh">简体中文</option>
      </select>
    </label>
  );
}

function NavButton({ active, onClick, label, icon }: { active: boolean; onClick: () => void; label: string; icon: string }) {
  return <button className={`nav-button ${active ? "active" : ""}`} onClick={onClick}><span>{icon}</span>{label}</button>;
}

function MetricCard({ title, value, note }: { title: string; value: string; note: string }) {
  return <section className="metric-card"><p>{title}</p><strong>{value}</strong><small>{note}</small></section>;
}

function SalesTable({ sales, currency, t, canRefund = false, onRefund }: {
  sales: SaleSummary[];
  currency: string;
  t: (key: MessageKey) => string;
  canRefund?: boolean;
  onRefund?: (sale: SaleSummary) => void;
}) {
  if (sales.length === 0) return <div className="empty-state">{t("recentSales")}: —</div>;
  return <div className="table-scroll"><table><thead><tr><th>{t("receipt")}</th><th>{t("total")}</th><th>{t("tax")}</th><th>{t("sales")}</th>{canRefund && <th />}</tr></thead>
    <tbody>{sales.map((sale) => <tr key={sale.id}><td><strong>{sale.transaction_no}</strong><small className="table-date">{new Date(sale.created_at).toLocaleString()}</small></td><td>{money(Number(sale.total), sale.currency_code || currency)}</td><td>{money(Number(sale.tax_amount), sale.currency_code || currency)}</td><td><span className="status-pill">{t(sale.status === "refunded" ? "refunded" : sale.status === "partially_refunded" ? "partiallyRefunded" : "sold")}</span></td>{canRefund && <td>{sale.status !== "refunded" && <button className="text-button" onClick={() => onRefund?.(sale)}>{t("refund")}</button>}</td>}</tr>)}</tbody>
  </table></div>;
}

export default App;
