WITH demo(name, category, price) AS (VALUES
  ('Empanadas de queso', 'Entradas', 3900),
  ('Papas rústicas', 'Acompañamientos', 4200),
  ('Pastel de choclo', 'Platos principales', 8500),
  ('Hamburguesa de la casa', 'Platos principales', 8900),
  ('Ensalada de quinoa', 'Entradas', 6900),
  ('Limonada con menta', 'Bebidas sin alcohol', 2900),
  ('Agua mineral', 'Bebidas sin alcohol', 1800),
  ('Cerveza lager', 'Cervezas', 3900),
  ('Copa de vino tinto', 'Vinos y cócteles', 4500),
  ('Mojito', 'Vinos y cócteles', 5200),
  ('Brownie con helado', 'Postres', 4500),
  ('Flan casero', 'Postres', 3500)
)
UPDATE products p SET category = demo.category
FROM demo WHERE lower(p.name) = lower(demo.name);

INSERT INTO products (name, category, price, available, description)
SELECT demo.name, demo.category, demo.price, true, demo.description
FROM (VALUES
  ('Empanadas de queso', 'Entradas', 3900, 'Masa frita y crujiente, rellena de queso derretido.'),
  ('Papas rústicas', 'Acompañamientos', 4200, 'Papas con piel, doradas al horno con hierbas.'),
  ('Pastel de choclo', 'Platos principales', 8500, 'Pino de carne y pollo cubierto con choclo molido y gratinado al horno.'),
  ('Hamburguesa de la casa', 'Platos principales', 8900, 'Carne a la plancha con queso, tomate, lechuga y salsa de la casa.'),
  ('Ensalada de quinoa', 'Entradas', 6900, 'Quinoa, palta, tomate y hojas verdes con aliño de limón.'),
  ('Limonada con menta', 'Bebidas sin alcohol', 2900, 'Limón recién exprimido, menta fresca y hielo.'),
  ('Agua mineral', 'Bebidas sin alcohol', 1800, ''),
  ('Cerveza lager', 'Cervezas', 3900, 'Rubia, suave y bien fría.'),
  ('Copa de vino tinto', 'Vinos y cócteles', 4500, ''),
  ('Mojito', 'Vinos y cócteles', 5200, 'Ron, menta, limón, azúcar y soda.'),
  ('Brownie con helado', 'Postres', 4500, 'Brownie de chocolate tibio con helado de vainilla.'),
  ('Flan casero', 'Postres', 3500, 'Flan de huevo y leche con caramelo.')
) AS demo(name, category, price, description)
WHERE NOT EXISTS (
  SELECT 1 FROM products WHERE lower(products.name) = lower(demo.name)
);
