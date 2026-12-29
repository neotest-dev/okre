-- Rebuild the editable CARTA NOCHE draft with the night-menu layout and content.
-- Safe to re-run: only updates an inactive draft that has not received this layout.
update public.menu_versions
set menu_data = $night_menu$[
  {
    "titulo": "Alitas", "pagina": 1,
    "presentacion": {
      "tipo": "alitas",
      "saboresIzquierda": ["BBQ", "ACEVICHADAS", "MARACUYÁ", "MANGO", "PIÑA"],
      "saboresDerecha": ["HAWAIANA", "BÚFALO", "PICANTE", "AJO", "OLIVO"],
      "observacion": "Todos los sabores pueden salir con picante, si así lo prefieren."
    },
    "platos": [
      {"nombre":"PERSONAL","descripcion":"5 piezas de alitas +\nPapas fritas +\nEnsalada\n(Puede elegir un sabor de la lista)","precio":17},
      {"nombre":"TAYPÁ","descripcion":"10 piezas de alitas +\nPapas fritas +\nEnsalada +\n(Pueden elegir 2 sabores de la lista)","precio":36},
      {"nombre":"COMBO PIQUEO","descripcion":"16 piezas de alitas +\nPapas fritas +\nEnsalada +\nPorción de chaufa\n(Pueden elegir 3 sabores de la lista)","precio":55},
      {"nombre":"COMBO FAMILIAR","descripcion":"25 piezas de alitas +\n2 porciones de papas fritas +\nEnsalada +\n2 porciones de chaufa\n(Pueden elegir 4 sabores de la lista)","precio":78}
    ]
  },
  {
    "titulo":"Carta","pagina":1,
    "platos":[
      {"nombre":"LOMO SALTADO","descripcion":"Trozos de lomo fino arrebozado con frescas verduras + papas fritas + arroz","precio":25},
      {"nombre":"TALLARÍN SALTADO","descripcion":"Pasta de tallarines + trozos de carne + especias orientales y criollas","precio":20},
      {"nombre":"POLLO A LA PLANCHA","descripcion":"Filete de pechuga + papas fritas crocantes + ensalada + cremas + arroz","precio":18},
      {"nombre":"SALTADO DE POLLO","descripcion":"Trozos de pechuga arrebozado con frescas verduras + papas fritas + arroz","precio":18},
      {"nombre":"CHAUFA DE POLLO","descripcion":"Arroz + huevo + trozos de pollo + especias orientales + wantán","precio":17},
      {"nombre":"CHAUFA DE CARNE","descripcion":"Arroz + huevo + trozos de carne + especias orientales + wantán","precio":19},
      {"nombre":"CHICHARRÓN DE POLLO","descripcion":"Arroz + papas fritas + trozos de pollo + ensalada","precio":20}
    ]
  },
  {
    "titulo":"Broaster","pagina":1,
    "platos":[
      {"nombre":"POLLO BROASTER","descripcion":"Papas fritas + pollo + ensalada","variantes":[
        {"etiqueta":"1/8 · Pierna","precio":15},{"etiqueta":"1/8 · Pecho","precio":16},
        {"etiqueta":"1/4 · Pierna","precio":19},{"etiqueta":"1/4 · Pecho","precio":22}
      ]},
      {"nombre":"ALITAS BROASTER · personal","descripcion":"5 piezas de alitas + papas fritas + ensalada","precio":17},
      {"nombre":"ALITAS BROASTER · familiar","descripcion":"12 piezas de alitas + papas fritas + ensalada","precio":40}
    ]
  },
  {
    "titulo":"Mollejitas","pagina":1,
    "platos":[
      {"nombre":"AL AJO / SILLAO","descripcion":"Yucas / papas fritas + mollejitas + zarza criolla","variantes":[
        {"etiqueta":"Personal (330 g)","precio":18},{"etiqueta":"Media fuente (500 g)","precio":35},{"etiqueta":"Una fuente (1000 g)","precio":75}
      ]}
    ]
  },
  {
    "titulo":"Parrillas","pagina":2,
    "platos":[
      {"nombre":"CHURRASCO DE RES","descripcion":"Corte de 400 gr + papas fritas + ensalada + cremas","precio":35},
      {"nombre":"POLLO A LA PARRILLA (pierna)","descripcion":"1/4 de pollo + papas fritas + ensalada + cremas","precio":22},
      {"nombre":"POLLO A LA PARRILLA (pechuga)","descripcion":"1/4 de pollo + papas fritas + ensalada + cremas","precio":25}
    ]
  },
  {
    "titulo":"Bebidas","pagina":2,"columnas":["Vaso","1 litro"],
    "platos":[
      {"nombre":"Limonada helada","variantes":[{"etiqueta":"Vaso","precio":4},{"etiqueta":"1 litro","precio":12}]},
      {"nombre":"Limonada frozen","variantes":[{"etiqueta":"Vaso","precio":5},{"etiqueta":"1 litro","precio":15}]},
      {"nombre":"Limonada blue berry","variantes":[{"etiqueta":"Vaso","precio":5},{"etiqueta":"1 litro","precio":15}]},
      {"nombre":"Limonada cherry","variantes":[{"etiqueta":"Vaso","precio":5},{"etiqueta":"1 litro","precio":15}]},
      {"nombre":"Chicha morada","variantes":[{"etiqueta":"Vaso","precio":5},{"etiqueta":"1 litro","precio":15}]}
    ]
  },
  {
    "titulo":"Gaseosas","pagina":2,
    "platos":[
      {"nombre":"Personal","precio":4},{"nombre":"1 litro","precio":8},{"nombre":"1.5 litro","precio":10},
      {"nombre":"Gordita","precio":6},{"nombre":"Agua San Luis","precio":3},
      {"nombre":"Agua San Luis (limón)","precio":4},{"nombre":"Agua San Luis (manzana)","precio":4}
    ]
  },
  {
    "titulo":"Cafés","pagina":3,
    "platos":[
      {"nombre":"ESPRESSO","descripcion":"Café puro, intenso y con mucho carácter","precio":6},
      {"nombre":"AMERICANO","descripcion":"Espresso con agua caliente, más suave, pero igual de delicioso","precio":8},
      {"nombre":"CAPPUCCINO","descripcion":"Equilibrio perfecto entre espresso, leche caliente y espuma de leche","precio":10}
    ]
  },
  {
    "titulo":"Adicionales","pagina":3,"subtitulo":"(disponible como complemento de platos principales)",
    "platos":[
      {"nombre":"Arroz blanco (porción)","precio":4},{"nombre":"Arroz chaufa (porción)","precio":6},
      {"nombre":"Papas fritas (porción)","precio":13},{"nombre":"Ensalada (porción)","precio":12},
      {"nombre":"Plátano frito (porción)","precio":4},{"nombre":"Huevo frito","precio":2}
    ]
  }
]$night_menu$::jsonb,
updated_at = now()
where title = 'CARTA NOCHE'
  and is_active = false
  and jsonb_typeof(menu_data) = 'array'
  and coalesce(menu_data -> 0 -> 'presentacion' ->> 'tipo', '') <> 'alitas';
