/** `menu.json` se conserva como respaldo y carta inicial importable. */
import data from "./menu.json";

export interface MenuItem {
  name: string;
  price?: number;
  description?: string;
  variants?: { label: string; price: number }[];
}

export interface MenuCategory {
  id: string;
  title: string;
  subtitle?: string;
  starters?: string[];
  columns?: string[];
  items: MenuItem[];
  page: number;
  hidden: boolean;
  presentation?: {
    title?: string;
    date?: string;
    note?: string;
    type?: string;
    flavorsLeft?: string[];
    flavorsRight?: string[];
    observation?: string;
  };
}

const slug = (s: string) =>
  s.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[^a-z0-9]+/g, "-").replace(/(^-|-$)/g, "");

export function normalizeMenu(source: unknown): MenuCategory[] {
  if (!Array.isArray(source)) return [];
  const ids = new Map<string, number>();
  return source.filter((c: any) => c && typeof c === "object" && Array.isArray(c.platos)).map((c: any) => {
    const baseId = slug(String(c.titulo ?? "Categoría"));
    const count = (ids.get(baseId) ?? 0) + 1;
    ids.set(baseId, count);
    return {
      id: count === 1 ? baseId : `${baseId}-${count}`,
      title: c.titulo === "Carta (Almuerzo)" ? "Carta" : String(c.titulo ?? "Categoría"),
      subtitle: c.subtitulo || undefined,
      starters: c.entradas?.length ? c.entradas : undefined,
      columns: c.columnas?.length ? c.columnas : undefined,
      page: Number(c.pagina) || 1,
      hidden: !!c.oculta,
      presentation: c.presentacion && typeof c.presentacion === "object" ? {
        title: typeof c.presentacion.titulo === "string" ? c.presentacion.titulo : undefined,
        date: typeof c.presentacion.fecha === "string" ? c.presentacion.fecha : undefined,
        note: typeof c.presentacion.nota === "string" ? c.presentacion.nota : undefined,
        type: typeof c.presentacion.tipo === "string" ? c.presentacion.tipo : undefined,
        flavorsLeft: Array.isArray(c.presentacion.saboresIzquierda) ? c.presentacion.saboresIzquierda.map(String) : undefined,
        flavorsRight: Array.isArray(c.presentacion.saboresDerecha) ? c.presentacion.saboresDerecha.map(String) : undefined,
        observation: typeof c.presentacion.observacion === "string" ? c.presentacion.observacion : undefined,
      } : undefined,
      items: c.platos.map((p: any) => ({
        name: String(p.nombre ?? ""),
        description: p.descripcion || undefined,
        price: p.precio === undefined || p.precio === null || p.precio === "" ? undefined : Number(p.precio),
        variants: p.variantes?.length
          ? p.variantes.map((x: any) => ({ label: String(x.etiqueta ?? ""), price: Number(x.precio) }))
          : undefined,
      })),
    };
  });
}

export function pagesForMenu(items: MenuCategory[]) {
  const visible = items.filter((c) => !c.hidden && c.items.length > 0);
  const pages = [...new Set(visible.map((c) => c.page))].sort((a, b) => a - b);
  return pages.map((page) => visible.filter((c) => c.page === page).map((c) => c.id));
}

export const menu = normalizeMenu(data);

export const formatPrice = (n: number) => n.toFixed(2);

export const bookPages: string[][] = pagesForMenu(menu);
