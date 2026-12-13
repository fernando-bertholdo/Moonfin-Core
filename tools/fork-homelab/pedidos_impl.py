"""pedidos_impl: andamento de cada pedido do Seerr para a ilha do Moonfin (rota GET /v1/pedidos do homelab-versoes).
Carregado por pedidos.py, que o recarrega sozinho quando este arquivo muda (sem reiniciar o servico).
So leitura. Fontes: /var/log/homelab-requests.csv (registro por pedido, a cada 5 min) e, ao vivo, o sqlite do
Seerr (pedido novo aparece na hora; titulo disponivel no Seerr vira pronto sem esperar o registro).
Resposta sem hash, release ou debrid: so etapa, horarios e textos prontos em portugues."""
import csv, json, os, sqlite3, sys, time, datetime
from zoneinfo import ZoneInfo

TZ = ZoneInfo('America/Sao_Paulo')

LEDGER = os.environ.get('PEDIDOS_CSV', '/var/log/homelab-requests.csv')
JANELA_PRONTO_H = 48   # pedidos prontos continuam aparecendo por 48 h (para o aviso e a fileira)
JANELA_ABERTO_D = 30   # pedidos abertos ha mais de 30 dias saem da lista
ETAPAS = ['pedido', 'busca', 'preparo', 'biblioteca', 'pronto']
TEXTO = {
    'pedido': ('Pedido recebido', 'O Seerr aprovou o pedido'),
    'busca': ('Procurando a melhor versão', 'Comparando versões no Real-Debrid e no TorBox'),
    'preparo': ('Preparando o arquivo', 'A versão escolhida está sendo preparada'),
    'biblioteca': ('Chegando na biblioteca', 'O Jellyfin está catalogando'),
    'pronto': ('Pronto para assistir', None),
    'em_breve': ('Em breve', 'Ainda não foi lançado. Começa sozinho quando sair'),
    'atencao': ('Precisa de atenção', 'Nenhuma versão boa por enquanto. Vamos tentar de novo'),
}
SEERR_DB = os.environ.get('PEDIDOS_SEERR_DB', '/home/fernando/media-stack/overseerr-config/db/db.sqlite3')
_cache = {'mtime': 0, 'rows': []}
_donos = {'t': 0, 'map': {}}

def _norm(u): return (u or '').replace('-', '').lower()

def donos():
    """pedido do Seerr -> id do usuario do Jellyfin que pediu (so leitura, cache de 60 s)."""
    if time.time() - _donos['t'] < 60: return _donos['map']
    m = {}
    try:
        c = sqlite3.connect('file:%s?mode=ro' % SEERR_DB, uri=True, timeout=5)
        for rid, jf in c.execute('select r.id, u.jellyfinUserId from media_request r join user u on u.id = r.requestedById'):
            m[str(rid)] = _norm(jf)
        c.close()
    except Exception:
        m = _donos['map']
    _donos.update(t=time.time(), map=m)
    return m

_seerr = {'t': 0, 'rows': []}

def seerr_vivo():
    """Pedidos do Seerr com o estado da midia (so leitura, cache de 15 s)."""
    if time.time() - _seerr['t'] < 15: return _seerr['rows']
    rows = []
    try:
        c = sqlite3.connect('file:%s?mode=ro' % SEERR_DB, uri=True, timeout=5)
        q = ('select r.id, r.status, r.createdAt, m.tmdbId, m.mediaType, m.status, m.mediaAddedAt, m.updatedAt '
             'from media_request r join media m on m.id = r.mediaId')
        for rid, rst, cri, tmdb, tipo, mst, add, upd in c.execute(q):
            rows.append({'req_id': str(rid), 'req_status': rst, 'criado': _utc(cri), 'tmdb': str(tmdb),
                         'tipo': tipo, 'media_status': mst, 'atualizado': _utc(add) or _utc(upd)})
        c.close()
    except Exception:
        rows = _seerr['rows']
    _seerr.update(t=time.time(), rows=rows)
    return rows

def _utc(s):
    """data do Seerr (UTC) -> hora local sem fuso, como as do registro."""
    try:
        d = datetime.datetime.strptime((s or '')[:19], '%Y-%m-%d %H:%M:%S')
        return d.replace(tzinfo=datetime.timezone.utc).astimezone(TZ).replace(tzinfo=None)
    except ValueError:
        return None

def _t(s):
    s = (s or '').strip()
    if not s: return None
    try: return datetime.datetime.strptime(s[:16], '%Y-%m-%d %H:%M')
    except ValueError: return None

def _iso(d): return d.strftime('%Y-%m-%dT%H:%M:00-03:00') if d else None

def _rows():
    try: m = os.stat(LEDGER).st_mtime
    except OSError: return []
    if m != _cache['mtime']:
        with open(LEDGER, newline='', encoding='utf-8') as f: _cache['rows'] = list(csv.DictReader(f))
        _cache['mtime'] = m
    return _cache['rows']

def _etapa(r):
    est = (r.get('riven_estado') or '').strip()
    mot = (r.get('riven_motivo') or '').lower()
    if _t(r.get('jellyfin')): return 'pronto'
    if est == 'Unreleased': return 'em_breve'
    if est in ('Failed',) or 'giveup' in mot or 'desist' in mot: return 'atencao'
    if any(_t(r.get(k)) for k in ('downloaded', 'completed', 'symlink')): return 'biblioteca'
    if _t(r.get('scraped')): return 'preparo'
    if _t(r.get('indexed')) or _t(r.get('riven_pedido')): return 'busca'
    return 'pedido'

LB_DIR = os.environ.get('PEDIDOS_LB_DIR', '/home/fernando/letterboxd-sync')
# Os 143 primeiros itens da watchlist entraram no Seerr num lote so (importacao do Letterboxd), em ordem de tmdb:
# o createdAt deles nao diz nada. Depois do fim do lote, o createdAt e a hora real em que o item entrou.
FIM_LOTE = '2026-11-22 07:20:59'
_lista = {}

def _pediu_lista():
    """A rota so repassa usuario e todos. Enquanto /v1/minha-lista nao existe (precisa reiniciar o servico),
    ?minha_lista=1 e lido da query que o handler da rota guarda na variavel local q."""
    f = sys._getframe(1)
    for _ in range(6):
        if f is None: break
        q = f.f_locals.get('q')
        if isinstance(q, dict) and 'minha_lista' in q:
            return str(q.get('minha_lista')) == '1'
        f = f.f_back
    return False

def _lb_slugs(seerr_uid):
    """Slugs da watchlist do Letterboxd desse usuario do Seerr (indice 0 = mais recente) e slug -> tmdb."""
    try:
        cfg = json.load(open(os.path.join(LB_DIR, 'config.json')))
        lb = next((u.get('letterboxd') for u in cfg.get('users', []) if u.get('seerr_user_id') == seerr_uid), None)
        if not lb: return [], {}
        cur = json.load(open(os.path.join(LB_DIR, 'state', '%s.current.json' % lb)))
        cache = json.load(open(os.path.join(LB_DIR, 'state', 'tmdb_cache.json')))
        return list(cur.get('slugs') or []), cache
    except Exception:
        return [], {}

def minha_lista(usuario):
    """Minha lista (watchlist do Seerr) do dono do token, da mais nova para a mais antiga (cache de 60 s).
    Itens com createdAt real (depois do lote de 22/11) vem primeiro, por createdAt; os do lote seguem a ordem
    do Letterboxd. source = letterboxd se o titulo esta na watchlist do Letterboxd, senao moonfin."""
    meu = _norm(usuario)
    if not meu: return []
    hit = _lista.get(meu)
    if hit and time.time() - hit[0] < 60: return hit[1]
    try:
        c = sqlite3.connect('file:%s?mode=ro' % SEERR_DB, uri=True, timeout=5)
        uid = next((i for i, jf in c.execute('select id, jellyfinUserId from user') if _norm(jf) == meu), None)
        rows = [] if uid is None else list(c.execute(
            'select tmdbId, mediaType, createdAt from watchlist where requestedById = ?', (uid,)))
        c.close()
    except Exception:
        return hit[1] if hit else []
    slugs, cache = _lb_slugs(uid)
    ordem_lb = {}
    for i, slug in enumerate(slugs):
        v = cache.get(slug)
        if v and v[1] != 'tv': ordem_lb.setdefault((str(v[0]), 'movie'), i)
        elif v: ordem_lb.setdefault((str(v[0]), 'tv'), i)
    novos, lote = [], []
    for tmdb, tipo, cri in rows:
        chave = (str(tmdb), 'tv' if tipo == 'tv' else 'movie')
        item = {'tmdbId': int(tmdb), 'mediaType': chave[1], 'addedAt': None,
                'source': 'letterboxd' if chave in ordem_lb else 'moonfin'}
        if (cri or '')[:19] > FIM_LOTE:
            d = _utc(cri)
            item['addedAt'] = d.strftime('%Y-%m-%dT%H:%M:%S-03:00') if d else None
            novos.append(((cri or '')[:19], item))
        else:
            lote.append((ordem_lb.get(chave, 10 ** 6), int(tmdb), item))
    out = [x[1] for x in sorted(novos, key=lambda x: x[0], reverse=True)] + [x[2] for x in sorted(lote, key=lambda x: (x[0], x[1]))]
    _lista[meu] = (time.time(), out)
    return out

def pedidos(agora=None, usuario=None, todos=False, com_lista=None):
    """usuario: id do Jellyfin do dono do token. Sem ele (ou todos=True), devolve os pedidos de todo mundo."""
    agora = agora or datetime.datetime.now()
    out = []
    dono = donos() if usuario and not todos else {}
    meu = _norm(usuario)
    vivo = {x['req_id']: x for x in seerr_vivo()}
    linhas = list(_rows())
    no_registro = {str(r.get('req_id')) for r in linhas}
    # pedido aprovado que o registro ainda nao viu (ele roda a cada 5 min): entra na hora, como "pedido".
    # status do pedido no Seerr: 1 aguardando aprovacao, 2 aprovado, 3 recusado, 4 falhou, 5 concluido.
    for v in vivo.values():
        if v['req_id'] in no_registro or v['req_status'] not in (2, 4, 5) or not v['criado']: continue
        linhas.append({'req_id': v['req_id'], 'tipo': 'show' if v['tipo'] == 'tv' else 'movie', 'tmdb': v['tmdb'],
                       'titulo': '', 'pedido': v['criado'].strftime('%Y-%m-%d %H:%M')})
    for r in linhas:
        if dono and dono.get(str(r.get('req_id'))) not in (None, meu): continue
        e = _etapa(r)
        v = vivo.get(str(r.get('req_id')))
        # o Seerr ja marcou como disponivel: pronto, sem esperar o registro.
        if v and v['media_status'] == 5 and e != 'pronto':
            e = 'pronto'
            r = dict(r, jellyfin=(v['atualizado'] or agora).strftime('%Y-%m-%d %H:%M'))
        # recusado no Seerr: some da lista; falhou: precisa de atencao.
        if v and v['req_status'] == 3: continue
        if v and v['req_status'] == 4 and e != 'pronto': e = 'atencao'
        quando = {
            'pedido': _t(r.get('pedido')),
            'busca': _t(r.get('indexed')) or _t(r.get('riven_pedido')),
            'preparo': _t(r.get('scraped')),
            'biblioteca': _t(r.get('downloaded')) or _t(r.get('completed')) or _t(r.get('symlink')),
            # a coluna jellyfin muda quando o arquivo e trocado (troca de versao); o pronto vale a 1a vez.
            'pronto': min([t for t in (_t(r.get('jellyfin')), _t(r.get('completed'))) if t], default=None) if _t(r.get('jellyfin')) else None,
        }
        if not quando['pedido']: continue
        # o registro guarda a 1a vez de cada coluna; re-buscas podem deixar horarios fora de ordem.
        fim = quando['pronto']
        prev = None
        for k in ETAPAS:
            v = quando[k]
            if v and fim and v > fim: v = fim
            if v and prev and v < prev: v = prev
            quando[k] = v
            if v: prev = v
        if e == 'pronto' and (agora - quando['pronto']).total_seconds() > JANELA_PRONTO_H * 3600: continue
        if e != 'pronto' and (agora - quando['pedido']).days > JANELA_ABERTO_D: continue
        tit, sub = TEXTO[e]
        leg = bool((r.get('ptbr') or '').strip())
        if e == 'pronto': sub = 'Legenda em português pronta' if leg else 'Legenda em português chegando'
        idx = ETAPAS.index(e) if e in ETAPAS else None
        out.append({
            'pedido_id': r.get('req_id'), 'meu': bool(meu) and dono.get(str(r.get('req_id'))) == meu, 'tipo': r.get('tipo'), 'tmdb': r.get('tmdb'), 'imdb': r.get('imdb') or None,
            'titulo': r.get('titulo'), 'etapa': e, 'indice': idx, 'total': len(ETAPAS) - 1,
            'texto': tit, 'detalhe': sub, 'progresso': None,
            'legenda_ptbr': leg,
            'horarios': {k: _iso(v) for k, v in quando.items() if v},
        })
    out.sort(key=lambda x: x['horarios'].get('pedido') or '', reverse=True)
    res = {'atualizado': _iso(datetime.datetime.fromtimestamp(_cache['mtime'])) if _cache['mtime'] else None,
           'pedidos': out}
    if com_lista if com_lista is not None else _pediu_lista():
        res['minha_lista'] = minha_lista(usuario)
    return res

if __name__ == '__main__':
    import json, sys
    print(json.dumps(donos(), indent=0)[:600])
    u = sys.argv[1] if len(sys.argv) > 1 else None
    print(json.dumps([(x['pedido_id'], x['titulo'], x['etapa'], x['meu']) for x in pedidos(usuario=u)['pedidos']], ensure_ascii=False))
