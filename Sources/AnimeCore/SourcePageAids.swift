import Foundation

/// What a source's unseen page needs besides its website: on Android the source
/// itself fetches everything its page loads, and the page is drawn all the time.
public enum SourcePageAids {
    /// Runs before the page's own scripts, after AniNext's `fetch`.
    ///
    /// The website's own scripts load in WebKit. One that it refuses there is
    /// asked for through the source, as Android does for all of them, and run in
    /// the place of the first; never one of a website's check. And what the page puts off until it is drawn
    /// happens after a moment even when WebKit doesn't draw it.
    public static let script = #"""
    (() => {
      const state = {failed: 0, fetched: 0, frames: 0, timers: 0};
      Object.defineProperty(window, '__aninextPage', {value: state});
      const tried = new WeakSet(); let turn = Promise.resolve();
      const copyOf = script => {
        const copy = document.createElement('script'), address = script.src, own = script.getAttribute('src');
        for (const {name, value} of script.attributes) if (!['src', 'integrity', 'crossorigin', 'async', 'defer'].includes(name)) copy.setAttribute(name, value);
        if (script.nonce) copy.nonce = script.nonce;
        // Bundlers ask the running script for its address to know which of their files it is.
        Object.defineProperty(copy, 'src', {value: address});
        copy.getAttribute = name => String(name).toLowerCase() === 'src' ? own : Element.prototype.getAttribute.call(copy, name);
        copy.async = false; tried.add(copy);
        return copy;
      };
      // As a file of its own: what it leaves for right after itself still has to
      // find it as the running script. As text only where the page forbids that.
      const run = (script, code) => new Promise(done => {
        const file = URL.createObjectURL(new Blob([code], {type: 'text/javascript'})), copy = copyOf(script);
        const end = () => { copy.remove(); URL.revokeObjectURL(file); done(); };
        copy.addEventListener('load', end);
        copy.addEventListener('error', () => {
          const text = copyOf(script); text.textContent = code;
          (document.head || document.documentElement).appendChild(text); text.remove(); end();
        });
        Element.prototype.setAttribute.call(copy, 'src', file);
        (document.head || document.documentElement).appendChild(copy);
      });
      window.addEventListener('error', event => {
        const script = event.target;
        if (!(script instanceof HTMLScriptElement) || tried.has(script)) return;
        let address; try { address = new URL(script.src, document.baseURI); } catch (error) { return; }
        if (address.protocol !== 'https:' || address.hostname !== location.hostname || address.pathname.startsWith('/cdn-cgi/') || state.failed >= 100) return;
        tried.add(script); state.failed += 1;
        event.stopImmediatePropagation();
        const code = window.fetch(address.href).then(answer => answer.ok ? answer.text() : Promise.reject(new Error('status ' + answer.status)));
        code.catch(() => {});
        // One after another, in the page's order.
        turn = turn.then(() => code).then(
          text => run(script, text).then(() => { state.fetched += 1; script.dispatchEvent(new Event('load')); }),
          () => { script.dispatchEvent(new Event('error')); });
      }, true);

      const draw = window.requestAnimationFrame.bind(window), waiting = new Map(); let next = 1;
      window.requestAnimationFrame = callback => {
        const id = next++;
        const go = (time, drawn) => {
          if (!waiting.delete(id)) return;
          state[drawn ? 'frames' : 'timers'] += 1;
          callback(time);
        };
        waiting.set(id, go);
        draw(time => go(time, true));
        setTimeout(() => go(performance.now(), false), 250);
        return id;
      };
      window.cancelAnimationFrame = id => { waiting.delete(id); };
    })();
    """#

    /// The page's own rules for scripts, with room for the ones above: they run from memory.
    public static func makingRoom(in policy: String) -> String {
        policy.split(separator: ",").map { rules in
            var parts = rules.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            func name(_ part: String) -> String { part.split(whereSeparator: \.isWhitespace).first?.lowercased() ?? "" }
            var places = parts.indices.filter { ["script-src", "script-src-elem"].contains(name(parts[$0])) }
            if places.isEmpty { places = parts.indices.filter { name(parts[$0]) == "default-src" } }
            for place in places where !parts[place].contains("'none'") && !parts[place].contains("blob:") { parts[place] += " blob:" }
            return parts.joined(separator: ";")
        }.joined(separator: ",")
    }

    /// For a report: what became of the page's own scripts, whether its menus
    /// react yet and whether it is being drawn.
    public static let facts = #"""
    (() => {
      const state = window.__aninextPage || {}, menus = Array.from(document.querySelectorAll('select'));
      const own = Array.from(document.scripts).filter(script => { try { return script.src && new URL(script.src).hostname === location.hostname; } catch (error) { return false; } });
      const loaded = new Set(performance.getEntriesByType('resource').map(entry => entry.name));
      const ready = menus.filter(menu => Object.keys(menu).some(key => key.startsWith('__react')));
      return [document.readyState, document.visibilityState,
        `${own.filter(script => loaded.has(script.src)).length} of ${own.length} own scripts answered`,
        `${state.failed || 0} refused, ${state.fetched || 0} of those run by the source`,
        `${menus.length} menus (${ready.length} ready${menus.length ? ': ' + menus.slice(0, 4).map(menu => String(menu.value).slice(0, 20)).join(', ') : ''})`,
        `${document.querySelectorAll('button').length} buttons`, `${document.querySelectorAll('h2').length} headings`,
        `drawn ${state.frames || 0} times, ${state.timers || 0} by the clock`].join('; ');
    })()
    """#
}
