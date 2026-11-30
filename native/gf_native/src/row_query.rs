//! Bounded synchronous queries over caller-owned integer columns.
use godot::global::Error;
use godot::prelude::*;

const MAX_ROWS: usize = 1_048_576;
const MAX_GROUPS: usize = 65_536;
const MAX_RELATIONS: usize = 8;

#[derive(GodotClass)]
#[class(init, internal, singleton)]
struct GfDataBatchQueryBackend {}

#[godot_api]
impl GfDataBatchQueryBackend {
    #[func]
    fn protocol_version(&self) -> i64 {
        1
    }

    #[func]
    fn select_members(
        &self,
        candidates: PackedInt32Array,
        flags: PackedInt64Array,
        required: i64,
        excluded: i64,
    ) -> Variant {
        encode_rows(members(
            candidates.as_slice(),
            flags.as_slice(),
            required,
            excluded,
        ))
    }

    #[func]
    fn select_ranked(
        &self,
        groups: PackedInt32Array,
        budgets: PackedInt32Array,
        priorities: PackedInt64Array,
        tie_ids: PackedInt64Array,
    ) -> Variant {
        encode_rows(ranked(
            groups.as_slice(),
            budgets.as_slice(),
            priorities.as_slice(),
            tie_ids.as_slice(),
        ))
    }

    #[func]
    fn group_first(
        &self,
        candidates: PackedInt32Array,
        keys: Array<PackedInt32Array>,
        ranks: PackedInt32Array,
        group_count: i64,
        guards: Array<PackedInt32Array>,
        excluded: PackedInt32Array,
    ) -> Variant {
        let Ok(n) = usize::try_from(group_count) else {
            return Error::ERR_INVALID_PARAMETER.to_variant();
        };
        if keys.is_empty()
            || keys.len() > MAX_RELATIONS
            || (!guards.is_empty() && guards.len() != keys.len())
        {
            return Error::ERR_INVALID_PARAMETER.to_variant();
        }
        // Keep the PackedArray owners alive while reading their slices. At most eight of each.
        let key_arrays: Vec<_> = keys.iter_shared().collect();
        let guard_arrays: Vec<_> = guards.iter_shared().collect();
        let key_slices: Vec<_> = key_arrays.iter().map(PackedInt32Array::as_slice).collect();
        let guard_slices: Vec<_> = guard_arrays
            .iter()
            .map(PackedInt32Array::as_slice)
            .collect();
        let result = grouped(
            candidates.as_slice(),
            &key_slices,
            ranks.as_slice(),
            n,
            &guard_slices,
            excluded.as_slice(),
        )
        .and_then(|(rows, offsets)| {
            let mut columns = Array::<PackedInt32Array>::new();
            columns.push(&packed(&rows)?);
            columns.push(&packed(&offsets)?);
            Ok(columns)
        });
        match result {
            Ok(columns) => columns.to_variant(),
            Err(error) => error.to_variant(),
        }
    }
}

fn buffer<T: Clone>(len: usize, initial: T) -> Result<Vec<T>, Error> {
    let mut values = Vec::new();
    values
        .try_reserve_exact(len)
        .map_err(|_| Error::ERR_OUT_OF_MEMORY)?;
    values.resize(len, initial);
    Ok(values)
}

fn packed(values: &[i32]) -> Result<PackedInt32Array, Error> {
    let mut result = PackedInt32Array::new();
    result.resize(values.len());
    if result.len() != values.len() {
        return Err(Error::ERR_OUT_OF_MEMORY);
    }
    result.as_mut_slice().copy_from_slice(values);
    Ok(result)
}

fn encode_rows(result: Result<Vec<i32>, Error>) -> Variant {
    match result.and_then(|values| packed(&values)) {
        Ok(rows) => rows.to_variant(),
        Err(error) => error.to_variant(),
    }
}

fn validate_candidates(candidates: &[i32], capacity: usize) -> Result<(), Error> {
    if capacity > MAX_ROWS || candidates.len() > MAX_ROWS {
        return Err(Error::ERR_INVALID_PARAMETER);
    }
    let mut seen = buffer(capacity, 0u8)?;
    for &row in candidates {
        let mark = seen.get_mut(row as usize).ok_or(Error::ERR_INVALID_DATA)?;
        if *mark != 0 {
            return Err(Error::ERR_INVALID_DATA);
        }
        *mark = 1;
    }
    Ok(())
}

fn members(
    candidates: &[i32],
    flags: &[i64],
    required: i64,
    excluded: i64,
) -> Result<Vec<i32>, Error> {
    validate_candidates(candidates, flags.len())?;
    let mut rows = Vec::new();
    rows.try_reserve_exact(candidates.len())
        .map_err(|_| Error::ERR_OUT_OF_MEMORY)?;
    for &row in candidates {
        let bits = flags[row as usize];
        if bits & required == required && bits & excluded == 0 {
            rows.push(row);
        }
    }
    Ok(rows)
}

fn grouped(
    candidates: &[i32],
    keys: &[&[i32]],
    ranks: &[i32],
    group_count: usize,
    guards: &[&[i32]],
    excluded: &[i32],
) -> Result<(Vec<i32>, Vec<i32>), Error> {
    let capacity = keys.first().ok_or(Error::ERR_INVALID_PARAMETER)?.len();
    if keys.len() > MAX_RELATIONS
        || group_count > MAX_GROUPS
        || ranks.len() > MAX_ROWS
        || keys.iter().any(|column| column.len() != capacity)
        || guards.len() != excluded.len()
        || (!guards.is_empty() && guards.len() != keys.len())
        || guards
            .iter()
            .any(|column| !column.is_empty() && column.len() != capacity)
    {
        return Err(Error::ERR_INVALID_PARAMETER);
    }
    validate_candidates(candidates, capacity)?;
    let sentinel = group_count as i32;
    if ranks.iter().any(|&rank| !(0..=sentinel).contains(&rank)) {
        return Err(Error::ERR_INVALID_DATA);
    }
    let mut earliest = buffer(candidates.len(), sentinel)?;
    for (relation, &column) in keys.iter().enumerate() {
        let guard = guards.get(relation).filter(|g| !g.is_empty());
        for (i, &candidate) in candidates.iter().enumerate() {
            let row = candidate as usize;
            if guard.is_some_and(|g| g[row] == excluded[relation]) {
                continue;
            }
            let key = column[row];
            if key != -1 {
                let rank = *ranks.get(key as usize).ok_or(Error::ERR_INVALID_DATA)?;
                earliest[i] = earliest[i].min(rank);
            }
        }
    }
    let mut offsets = buffer(group_count + 1, 0i32)?;
    for &rank in &earliest {
        if rank != sentinel {
            offsets[rank as usize + 1] += 1;
        }
    }
    for i in 0..group_count {
        offsets[i + 1] += offsets[i];
    }
    let mut cursor = buffer(group_count, 0i32)?;
    cursor.copy_from_slice(&offsets[..group_count]);
    let mut rows = buffer(offsets[group_count] as usize, 0i32)?;
    for (&row, rank) in candidates.iter().zip(earliest) {
        if rank == sentinel {
            continue;
        }
        let slot = &mut cursor[rank as usize];
        rows[*slot as usize] = row;
        *slot += 1;
    }
    Ok((rows, offsets))
}

fn ranked(
    groups: &[i32],
    budgets: &[i32],
    priorities: &[i64],
    ids: &[i64],
) -> Result<Vec<i32>, Error> {
    let n = groups.len();
    let g = budgets.len();
    if n > MAX_ROWS || g > MAX_GROUPS || priorities.len() != n || ids.len() != n {
        return Err(Error::ERR_INVALID_PARAMETER);
    }
    if budgets.iter().any(|&b| b < 0) {
        return Err(Error::ERR_INVALID_DATA);
    }
    let mut offsets = buffer(g + 1, 0i32)?;
    for &group in groups {
        let group = usize::try_from(group).map_err(|_| Error::ERR_INVALID_DATA)?;
        if group >= g {
            return Err(Error::ERR_INVALID_DATA);
        }
        offsets[group + 1] += 1;
    }
    let mut kept = 0;
    for i in 0..g {
        kept += offsets[i + 1].min(budgets[i]) as usize;
        offsets[i + 1] += offsets[i];
    }
    if kept == 0 {
        return Ok(Vec::new());
    }
    if kept == n {
        let mut rows = buffer(n, 0i32)?;
        for (row, value) in rows.iter_mut().enumerate() {
            *value = row as i32;
        }
        return Ok(rows);
    }
    let mut cursor = buffer(g, 0i32)?;
    cursor.copy_from_slice(&offsets[..g]);
    let mut indices = buffer(n, 0i32)?;
    for (row, &group) in groups.iter().enumerate() {
        let slot = &mut cursor[group as usize];
        indices[*slot as usize] = row as i32;
        *slot += 1;
    }
    let mut keep = buffer(n, 0u8)?;
    for group in 0..g {
        let k = budgets[group] as usize;
        if k == 0 {
            continue;
        }
        let span = &mut indices[offsets[group] as usize..offsets[group + 1] as usize];
        if k < span.len() {
            span.select_nth_unstable_by_key(k, |&row| {
                (priorities[row as usize], ids[row as usize], row)
            });
        }
        for &row in span.iter().take(k) {
            keep[row as usize] = 1;
        }
    }
    let mut rows = Vec::new();
    rows.try_reserve_exact(kept)
        .map_err(|_| Error::ERR_OUT_OF_MEMORY)?;
    rows.extend(
        keep.into_iter()
            .enumerate()
            .filter_map(|(row, flag)| (flag != 0).then_some(row as i32)),
    );
    Ok(rows)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn stable_queries_match_independent_oracles() {
        for seed in 0..73i32 {
            let n = 157i32;
            let flags: Vec<_> = (0..n).map(|i| i64::from((i * 17 + seed) % 16)).collect();
            let active: Vec<_> = (0..n).rev().filter(|i| (i + seed) % 4 != 0).collect();
            let expected: Vec<_> = active
                .iter()
                .copied()
                .filter(|&r| flags[r as usize] & 7 == 3)
                .collect();
            assert_eq!(members(&active, &flags, 3, 4), Ok(expected));
            let a: Vec<_> = (0..n).map(|i| (i * 3 + seed) % 17 - 1).collect();
            let b: Vec<_> = (0..n).map(|i| (i * 7 + seed) % 17 - 1).collect();
            let guards: Vec<_> = (0..n).map(|i| (i + seed) % 3).collect();
            let ranks: Vec<_> = (0..16).map(|i| (i * 7 + seed) % 6).collect();
            let (mut rows, mut offsets, mut seen) = (Vec::new(), vec![0], vec![false; n as usize]);
            for group in 0..5 {
                for &r in &active {
                    let i = r as usize;
                    let matches = |key: i32| ranks.get(key as usize) == Some(&group);
                    if !seen[i] && (matches(a[i]) || (guards[i] != 2 && matches(b[i]))) {
                        seen[i] = true;
                        rows.push(r);
                    }
                }
                offsets.push(rows.len() as i32);
            }
            assert_eq!(
                grouped(&active, &[&a, &b], &ranks, 5, &[&[], &guards], &[0, 2]),
                Ok((rows, offsets))
            );
            let groups: Vec<_> = (0..n).map(|i| (i * 7 + seed) % 5).collect();
            let priorities: Vec<_> = (0..n).map(|i| i64::from((i + seed) % 7) - 3).collect();
            let ids: Vec<_> = (0..n)
                .map(|i| (i64::from((i * 9 + seed) % 15) - 7) << 42)
                .collect();
            let budgets = [0, 1, 9, 32, 100];
            let mut expected = Vec::new();
            for (g, &budget) in budgets.iter().enumerate() {
                let mut members: Vec<_> =
                    (0..n).filter(|&r| groups[r as usize] == g as i32).collect();
                members.sort_by_key(|&r| (priorities[r as usize], ids[r as usize], r));
                expected.extend(members.into_iter().take(budget as usize));
            }
            expected.sort();
            assert_eq!(ranked(&groups, &budgets, &priorities, &ids), Ok(expected));
        }
    }

    #[test]
    fn rejects_bad_domains_and_does_not_rank_by_arithmetic_difference() {
        assert_eq!(
            ranked(
                &[0, 0, 0],
                &[1],
                &[i64::MIN, i64::MAX, i64::MIN],
                &[i64::MAX, 0, i64::MIN]
            ),
            Ok(vec![2])
        );
        assert_eq!(
            members(&[1, 1], &[0, 0], 0, 0),
            Err(Error::ERR_INVALID_DATA)
        );
        assert_eq!(ranked(&[1], &[0], &[0], &[0]), Err(Error::ERR_INVALID_DATA));
        assert_eq!(
            grouped(&[0], &[&[-2]], &[], 0, &[], &[]),
            Err(Error::ERR_INVALID_DATA)
        );
        assert_eq!(
            grouped(&[], &[&[]], &[], MAX_GROUPS + 1, &[], &[]),
            Err(Error::ERR_INVALID_PARAMETER)
        );
    }
}
