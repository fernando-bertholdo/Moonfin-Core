"""pedidos: rota GET /v1/pedidos do homelab-versoes (ilha de andamento do Moonfin).
Carregador fino: o codigo de verdade fica em pedidos_impl.py e e recarregado sozinho quando o arquivo muda,
entao mudancas na ilha nao precisam reiniciar o homelab-versoes."""
import importlib.util, os

_IMPL = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'pedidos_impl.py')
_mod = {'mtime': None, 'm': None}

def _impl():
    m = os.stat(_IMPL).st_mtime
    if m != _mod['mtime']:
        spec = importlib.util.spec_from_file_location('pedidos_impl', _IMPL)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        _mod.update(mtime=m, m=mod)
    return _mod['m']

def pedidos(*a, **k): return _impl().pedidos(*a, **k)
def donos(): return _impl().donos()

if __name__ == '__main__':
    import json, sys
    u = sys.argv[1] if len(sys.argv) > 1 else None
    print(json.dumps([(x['pedido_id'], x['tmdb'], x['titulo'], x['etapa'], x['meu']) for x in pedidos(usuario=u)['pedidos']], ensure_ascii=False))
