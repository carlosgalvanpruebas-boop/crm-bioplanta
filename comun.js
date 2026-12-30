// Cierra la sesión tras 2 horas sin uso: los computadores del mostrador se comparten.
(() => {
  const LIMITE = 2 * 60 * 60 * 1000, K = 'ultima-actividad';
  const leer = () => { try { return +localStorage.getItem(K) || 0; } catch (e) { return 0; } };
  const marcar = () => { try { localStorage.setItem(K, Date.now()); } catch (e) {} };
  const revisar = async () => {
    const u = leer();
    if (!u || Date.now() - u < LIMITE) return false;
    try { localStorage.removeItem(K); } catch (e) {}
    try { await sb.auth.signOut({ scope: 'local' }); } catch (e) {}
    window.location.href = 'login.html';
    return true;
  };
  revisar().then(fuera => {
    if (fuera) return;
    marcar();
    let t = 0;
    ['click', 'keydown', 'touchstart', 'scroll'].forEach(ev => document.addEventListener(ev, () => { if (Date.now() - t > 30000) { t = Date.now(); marcar(); } }, { passive: true, capture: true }));
    setInterval(revisar, 60000);
    document.addEventListener('visibilitychange', () => { if (!document.hidden) revisar(); });
  });
})();
