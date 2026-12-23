// Lists what changed between two ledgers as short strings, so a task can state
// every change it allows and anything else counts as a side effect.
const volatile = new Set(['assistantOrigin', 'assistantLastEdit', 'updated', 'snapshotAt', 'balanceRevision', 'balanceAppliedAt', 'archivedAt', 'recurrenceAnchor', 'renewalAmountUnknown']);
const isRecord = value => value !== null && typeof value === 'object' && !Array.isArray(value);
const isEmpty = value => value == null || value === '' || value === false ||
  (Array.isArray(value) ? value.length === 0 : isRecord(value) && Object.values(value).every(isEmpty));
const label = item => item.name ?? item.merchant ?? item.store ?? item.id;

export function diff(before, after, path = '') {
  if (Object.is(before, after) || (isEmpty(before) && isEmpty(after))) return [];
  const list = Array.isArray(before) ? before : after;
  if (Array.isArray(list) && [...(before ?? []), ...(after ?? [])].every(item => isRecord(item) && item.id)) {
    const old = new Map((before ?? []).map(item => [item.id, item])), current = new Map((after ?? []).map(item => [item.id, item]));
    return [
      ...[...old.values()].filter(item => !current.has(item.id)).map(item => `-${path}:${label(item)}`),
      ...[...current.values()].flatMap(item => old.has(item.id) ? diff(old.get(item.id), item, `${path}:${label(old.get(item.id))}`) : [`+${path}:${label(item)}`]),
    ];
  }
  if ((isRecord(before) || before == null) && (isRecord(after) || after == null)) {
    return [...new Set([...Object.keys(before ?? {}), ...Object.keys(after ?? {})])]
      .filter(key => !volatile.has(key))
      .flatMap(key => diff(before?.[key], after?.[key], path ? `${path}.${key}` : key));
  }
  return JSON.stringify(before) === JSON.stringify(after) ? [] : [`${path}=${JSON.stringify(after)}`];
}
