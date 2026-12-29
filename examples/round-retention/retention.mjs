// Role-only inputs. No messages, timestamps, model or storage.
export function partition(roles, keep = 1, cap = 500) {
  if (typeof roles !== 'string' || /[^UAT]/.test(roles) ||
      !Number.isSafeInteger(keep) || keep < 0 ||
      !Number.isSafeInteger(cap) || cap < 0) throw new TypeError('Bad role stream or budget');
  const rounds = [];
  for (let i = 0; i < roles.length; i++) {
    if (roles[i] === 'U') rounds.push({at:i,complete:false});
    if (roles[i] === 'A' && rounds.length) rounds.at(-1).complete = true;
  }
  const done = rounds.filter(r => r.complete);
  const tail = rounds.at(-1);
  let stop = tail && !tail.complete ? tail.at : null;
  if (keep > 0 && done.length) stop = done[Math.max(0,done.length-keep)].at;
  // Without a protected anchor the historical rule conservatively keeps all.
  let cut = 0;
  if (stop !== null) {
    for (let i = 0; i < rounds.length && rounds[i].at < stop; i++) {
      const end = rounds[i+1]?.at ?? roles.length;
      if (!rounds[i].complete || end > cap) break;
      cut = end;
    }
  }
  return {summarize:roles.slice(0,cut), retain:roles.slice(cut)};
}
