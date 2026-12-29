export type EditableMenuData = Array<{
  titulo: string;
  pagina: number;
  oculta?: boolean;
  subtitulo?: string;
  presentacion?: {
    titulo?: string; fecha?: string; nota?: string; tipo?: string;
    saboresIzquierda?: string[]; saboresDerecha?: string[]; observacion?: string;
  };
  entradas?: string[];
  columnas?: string[];
  platos: Array<{
    nombre: string;
    descripcion?: string;
    precio?: number;
    variantes?: Array<{ etiqueta: string; precio: number }>;
  }>;
}>;

export function isValidMenuData(value: unknown): value is EditableMenuData {
  if (!Array.isArray(value) || value.length < 1 || value.length > 40) return false;
  return value.every((category) => {
    if (!category || typeof category !== "object") return false;
    const c = category as Record<string, unknown>;
    if (typeof c.titulo !== "string" || !c.titulo.trim() || c.titulo.length > 100) return false;
    if (!Number.isInteger(c.pagina) || Number(c.pagina) < 1 || Number(c.pagina) > 40) return false;
    if (c.subtitulo !== undefined && (typeof c.subtitulo !== "string" || c.subtitulo.length > 500)) return false;
    if (c.presentacion !== undefined) {
      if (!c.presentacion || typeof c.presentacion !== "object" || Array.isArray(c.presentacion)) return false;
      const presentation = c.presentacion as Record<string, unknown>;
      if (presentation.titulo !== undefined && (typeof presentation.titulo !== "string" || presentation.titulo.length > 100)) return false;
      if (presentation.fecha !== undefined && (typeof presentation.fecha !== "string" || presentation.fecha.length > 100)) return false;
      if (presentation.nota !== undefined && (typeof presentation.nota !== "string" || presentation.nota.length > 500)) return false;
      if (presentation.tipo !== undefined && (typeof presentation.tipo !== "string" || presentation.tipo.length > 40)) return false;
      for (const key of ["saboresIzquierda", "saboresDerecha"] as const) {
        const flavors = presentation[key];
        if (flavors !== undefined && (!Array.isArray(flavors) || flavors.length > 30
          || flavors.some((flavor) => typeof flavor !== "string" || flavor.length > 100))) return false;
      }
      if (presentation.observacion !== undefined
        && (typeof presentation.observacion !== "string" || presentation.observacion.length > 500)) return false;
    }
    if (c.oculta !== undefined && typeof c.oculta !== "boolean") return false;
    if (c.entradas !== undefined && (!Array.isArray(c.entradas) || c.entradas.some((v) => typeof v !== "string" || v.length > 120))) return false;
    if (c.columnas !== undefined && (!Array.isArray(c.columnas) || c.columnas.some((v) => typeof v !== "string" || v.length > 80))) return false;
    if (!Array.isArray(c.platos) || c.platos.length > 150) return false;
    return c.platos.every((item) => {
      if (!item || typeof item !== "object") return false;
      const p = item as Record<string, unknown>;
      if (typeof p.nombre !== "string" || !p.nombre.trim() || p.nombre.length > 120) return false;
      if (p.descripcion !== undefined && (typeof p.descripcion !== "string" || p.descripcion.length > 500)) return false;
      if (p.precio !== undefined && (typeof p.precio !== "number" || !Number.isFinite(p.precio) || p.precio < 0 || p.precio > 100_000)) return false;
      if (p.variantes !== undefined) {
        if (!Array.isArray(p.variantes) || p.variantes.length > 20) return false;
        if (!p.variantes.every((variant) => variant && typeof variant.etiqueta === "string" && variant.etiqueta.trim()
          && variant.etiqueta.length <= 100 && typeof variant.precio === "number"
          && Number.isFinite(variant.precio) && variant.precio >= 0 && variant.precio <= 100_000)) return false;
      }
      return true;
    });
  });
}
