import importlib.util, json, sys
s = importlib.util.spec_from_file_location('pi', sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
d = m.pedidos(todos=True)
print(d['atualizado'])
for x in d['pedidos']: print(x['pedido_id'], x['tmdb'], x['etapa'], x['horarios'])
