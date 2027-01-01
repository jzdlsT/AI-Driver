"""Standalone residual experiment. Synthetic dashboard only, no file I/O or weights."""
import numpy as np

HISTORY, HORIZON = 6, 2  # 10 Hz, target 0.2 s ahead


def drive(seed, scale, delay, size=420):
    """Independent scripted commands. Only rounded indicated speed exits the plant."""
    rng = np.random.default_rng(seed)
    speed, pedal, turn = 26., 0., 0.
    remaining = 0
    obs = []
    for _ in range(size):
        if remaining <= 0:
            target = rng.uniform(-.65, 1) if 16 < speed < 52 else (.85 if speed <= 16 else -.5)
            steer = rng.uniform(-.8, .8)
            remaining = rng.integers(5, 23)
        remaining -= 1
        pedal += .42 * (target - pedal)
        turn += .28 * (steer - turn)
        g, b = max(pedal, 0.), max(-pedal, 0.)
        obs.append([round(speed*3.6)/3.6, g, b, abs(turn)])
        if len(obs) == 1:
            response = 0.
        response += delay*(scale*(6*g - 10*b)/(1+turn**2) - response)
        speed += .1*(response - .25 - .00065*speed**2)
    return np.asarray(obs)


def windows(raw):
    v, g, b, _ = raw.T
    # All models receive identical histories and forecast residuals to this prior.
    prior = 5*g - 9*b - .25 - .00065*v**2
    features = np.column_stack([v/40, g, b, raw[:, 3], np.diff(v, prepend=v[0])*2])
    i = np.arange(HISTORY, len(raw)-HORIZON)
    x = features[i[:, None]+np.arange(1-HISTORY, 1)]
    y = (v[i+HORIZON]-v[i])/(.1*HORIZON)-prior[i]
    return x, y[:, None]


def linear(x, y, weights=False):
    """Recursive least squares on the training streams, frozen before holdouts."""
    x = x.reshape(len(x), -1)
    w = np.zeros((x.shape[1]+1, 1))
    cov = np.eye(len(w))*3
    for row, target in zip(x, y):
        z = np.append(row, 1.)
        u = cov @ z
        k = u/(1+u @ z)
        w += k[:, None]*(target-z @ w)
        cov -= np.outer(k, u)
    if weights:
        return w
    return lambda a: a.reshape(len(a), -1) @ w[:-1] + w[-1]


def forward(p, x):
    if len(p) == 2:
        flat = x.reshape(len(x), -1)
        h = np.tanh(flat @ p[0][:-1]+p[0][-1])
        cache = flat
    else:
        cache = []
        h = np.zeros((len(x), len(p[-1])-1))
        for u in x.transpose(1, 0, 2):
            joined = np.column_stack([u, h, np.ones(len(x))])
            z, r = [1/(1+np.exp(-(joined @ m))) for m in p[:2]]
            reset = np.column_stack([u, r*h, np.ones(len(x))])
            cand = np.tanh(reset @ p[2])
            cache.append((h, joined, reset, z, r, cand))
            h = h + z*(cand-h)
    return h @ p[-1][:-1]+p[-1][-1], h, cache


def gradients(p, x, y):
    pred, h, cache = forward(p, x)
    err = (pred-y)/len(x)
    grad = [np.zeros_like(w) for w in p]
    grad[-1] = np.column_stack([h, np.ones(len(x))]).T @ err
    dh = err @ p[-1][:-1].T
    if len(p) == 2:
        grad[0] = np.column_stack([cache, np.ones(len(x))]).T @ (dh*(1-h*h))
    else:
        for old, joined, reset, z, r, cand in reversed(cache):
            dz = dh*(cand-old)*z*(1-z)
            dc = dh*z*(1-cand*cand)
            drh = dc @ p[2][x.shape[2]:-1].T
            dr = drh*old*r*(1-r)
            grad[0] += joined.T @ dz
            grad[1] += joined.T @ dr
            grad[2] += reset.T @ dc
            dh = (dh*(1-z)+drh*r + dz @ p[0][x.shape[2]:-1].T
                  + dr @ p[1][x.shape[2]:-1].T)
    return grad


def fit(x, y, recurrent, seed, weights=False):
    rng = np.random.default_rng(seed)
    hidden = 8 if recurrent else 12
    shapes = ([(x.shape[2]+hidden+1, hidden)]*3 if recurrent else
              [(x.shape[1]*x.shape[2]+1, hidden)]) + [(hidden+1, 1)]
    p = [rng.normal(0, .18, shape) for shape in shapes]
    # Check the handwritten backward pass against a directional derivative.
    d = [rng.normal(size=a.shape) for a in p]
    def cost(e):
        pred = forward([a+e*b for a, b in zip(p, d)], x[:12])[0]
        return .5*np.mean((pred-y[:12])**2)
    actual = sum((u*v).sum() for u, v in zip(gradients(p, x[:12], y[:12]), d))
    np.testing.assert_allclose(actual, (cost(1e-6)-cost(-1e-6))/2e-6, atol=1e-7)
    m, v = [[np.zeros_like(a) for a in p] for _ in range(2)]
    step = 0
    for _ in range(18):
        for batch in np.array_split(rng.permutation(len(x)), 32):
            step += 1
            for i, grad in enumerate(gradients(p, x[batch], y[batch])):
                m[i] = .9*m[i]+.1*grad
                v[i] = .999*v[i]+.001*grad**2
                p[i] -= .01*m[i]/(1-.9**step)/(np.sqrt(v[i]/(1-.999**step))+1e-8)
    if weights:
        return p
    return lambda a: forward(p, a)[0]


if __name__ == '__main__':
    # Split whole drives, never random overlapping windows across sets.
    streams = [windows(drive(i, [.8, 1., 1.2][i%3], [.38, .62][i%2])) for i in range(9)]
    x, y = [np.concatenate(a) for a in zip(*streams)]
    test = [windows(drive(*args)) for args in [(31, 1., .5), (32, .65, .28), (33, 1.32, .78)]]
    print('training', len(x), 'test', [len(a) for a, _ in test])
    for name, fn in [('prior', lambda a: 0.), ('RLS', linear(x, y)),
                     ('MLP', fit(x, y, False, 143)), ('GRU', fit(x, y, True, 143))]:
        print(name, *[round(float(np.abs(fn(a)-b).mean()), 4) for a, b in test])
