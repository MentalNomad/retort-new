import { ajax } from "discourse/lib/ajax";

const pending = new WeakMap();

function apply(post, result) {
  post.can_retort = result.can_retort;
  post.retorts = result.retorts;
}

export async function refreshRetorts(post) {
  const current = pending.get(post);
  if (current) {
    current.refresh = true;
    return;
  }

  const state = {};
  pending.set(post, state);
  try {
    do {
      state.refresh = false;
      const result = await ajax(`/retorts/${post.id}.json`);
      if (pending.get(post) !== state) {
        return;
      }
      apply(post, result);
    } while (state.refresh);
  } catch (error) {
    if (pending.get(post) === state && [403, 404].includes(error?.status)) {
      apply(post, { can_retort: false, retorts: null });
    }
  } finally {
    if (pending.get(post) === state) {
      pending.delete(post);
    }
  }
}

export async function setRetort(post, emoji, active) {
  // Supersede a slow GET. Coalesce any notifications during this write into
  // one more authorized read, so an earlier response cannot win the race.
  const state = { refresh: pending.has(post) };
  pending.set(post, state);
  try {
    const result = await ajax(`/retorts/${post.id}.json`, {
      type: "POST",
      data: { retort: emoji, active },
    });
    if (pending.get(post) === state) {
      apply(post, result);
    }
  } finally {
    if (pending.get(post) === state) {
      pending.delete(post);
      if (state.refresh) {
        await refreshRetorts(post);
      }
    }
  }
}
