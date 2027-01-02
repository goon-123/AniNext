//! Calls the daily extension tracker listed as missing. Build 302: filling a
//! given map with pairs and the app's own name. Build 273: hexadecimal text of whole numbers, destructuring a Sort selection,
//! `Iterable.elementAt`, `String.CASE_INSENSITIVE_ORDER` through Kotlin,
//! iterating a `LongRange` and OkHttp's empty cookie jar.
use dexvm::vm::error::JvmError;
use dexvm::vm::object::{ArrayData, Native};
use dexvm::vm::{FieldRef, NatErr, NativeEntry, NativeFn, Vm};
use dexvm::JValue;

use super::kotlin_collection_compat::{charge, invoke};

type R = Result<JValue, NatErr>;
const HEX: &str = "Lkotlin/text/HexExtensionsKt;";
const SELECTION: &str = "Leu/kanade/tachiyomi/source/model/Filter$Sort$Selection;";
const LONG_RANGE: &str = "Lkotlin/ranges/LongRange;";
const LONG_ITERATOR: &str = "Lkotlin/collections/LongIterator;";
const COOKIES: &str = "Lokhttp3/CookieJar;";
const MAPS: &str = "Lkotlin/collections/MapsKt;";
const PACKAGE_MANAGER: &str = "Landroid/content/pm/PackageManager;";

fn npe(vm: &mut Vm) -> NatErr {
    NatErr::Throw(vm.err_npe())
}
fn rethrow(error: JvmError) -> NatErr {
    match error {
        JvmError::Uncaught(object) => NatErr::Throw(object),
        other => NatErr::Fatal(other),
    }
}

// MARK: Number.toHexString

/// `HexFormat.number` has no builder here, so a format can only carry the
/// default prefix, suffix and leading zeros; its letter case is honoured.
fn number_hex(vm: &mut Vm, args: &[JValue], digits: usize, defaults: bool) -> R {
    charge(vm, 1)?;
    let value = match args[0] {
        JValue::Long(value) => value as u64,
        other => other.as_int() as u64,
    };
    let bits = digits as u32 * 4;
    let value = if bits == 64 {
        value
    } else {
        value & ((1 << bits) - 1)
    };
    let uppercase = if defaults && args[2].as_int() & 1 != 0 {
        false
    } else {
        match vm.payload_of(args[1]) {
            Some(Native::HexFormat(state)) => state.uppercase,
            _ => return Err(npe(vm)),
        }
    };
    let text = if uppercase {
        format!("{value:0digits$X}")
    } else {
        format!("{value:0digits$x}")
    };
    Ok(vm.alloc_string(&text))
}
fn byte_hex(vm: &mut Vm, args: &[JValue]) -> R {
    number_hex(vm, args, 2, false)
}
fn byte_hex_default(vm: &mut Vm, args: &[JValue]) -> R {
    number_hex(vm, args, 2, true)
}
fn short_hex(vm: &mut Vm, args: &[JValue]) -> R {
    number_hex(vm, args, 4, false)
}
fn short_hex_default(vm: &mut Vm, args: &[JValue]) -> R {
    number_hex(vm, args, 4, true)
}
fn int_hex(vm: &mut Vm, args: &[JValue]) -> R {
    number_hex(vm, args, 8, false)
}
fn int_hex_default(vm: &mut Vm, args: &[JValue]) -> R {
    number_hex(vm, args, 8, true)
}
fn long_hex(vm: &mut Vm, args: &[JValue]) -> R {
    number_hex(vm, args, 16, false)
}
fn long_hex_default(vm: &mut Vm, args: &[JValue]) -> R {
    number_hex(vm, args, 16, true)
}

// MARK: Filter.Sort.Selection

fn selection(vm: &mut Vm, value: JValue) -> Result<(i32, bool), NatErr> {
    match vm.payload_of(value) {
        Some(Native::SortSelection { index, ascending }) => Ok((index, ascending)),
        _ => Err(npe(vm)),
    }
}
fn selection_index(vm: &mut Vm, args: &[JValue]) -> R {
    Ok(JValue::Int(selection(vm, args[0])?.0))
}
fn selection_ascending(vm: &mut Vm, args: &[JValue]) -> R {
    Ok(JValue::Int(i32::from(selection(vm, args[0])?.1)))
}

// MARK: Collections

fn outside(vm: &mut Vm, message: String) -> NatErr {
    NatErr::Throw(vm.throwable_of("Ljava/lang/IndexOutOfBoundsException;", message))
}
/// A list is asked for the element; anything else is walked only that far.
fn element_at(vm: &mut Vm, args: &[JValue]) -> R {
    let index = args[1].as_int();
    if args[0].is_null_ref() {
        return Err(npe(vm));
    }
    let list = vm
        .ensure_class_by_desc("Ljava/util/List;")
        .map_err(NatErr::Fatal)?;
    let class = vm.arena.objects[args[0].as_obj() as usize].class;
    if vm.is_assignable(class, list).map_err(NatErr::Fatal)? {
        return invoke(vm, args[0], "get", "(I)Ljava/lang/Object;", vec![args[1]]);
    }
    if index >= 0 {
        let iterator = invoke(vm, args[0], "iterator", "()Ljava/util/Iterator;", vec![])?;
        let mut position = 0;
        while invoke(vm, iterator, "hasNext", "()Z", vec![])?.as_int() != 0 {
            let element = invoke(vm, iterator, "next", "()Ljava/lang/Object;", vec![])?;
            if position == index {
                return Ok(element);
            }
            position += 1;
        }
    }
    Err(outside(
        vm,
        format!("Collection doesn't contain element at index {index}."),
    ))
}
/// `pairs.toMap(destination)` puts each pair into the caller's own map, in
/// order, and returns that map.
fn put_pairs(vm: &mut Vm, pairs: &[JValue], destination: JValue) -> R {
    for pair in pairs {
        let key = invoke(vm, *pair, "getFirst", "()Ljava/lang/Object;", vec![])?;
        let value = invoke(vm, *pair, "getSecond", "()Ljava/lang/Object;", vec![])?;
        invoke(
            vm,
            destination,
            "put",
            "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
            vec![key, value],
        )?;
    }
    Ok(destination)
}
fn iterable_to_map(vm: &mut Vm, args: &[JValue]) -> R {
    if args[1].is_null_ref() {
        return Err(npe(vm));
    }
    let iterator = invoke(vm, args[0], "iterator", "()Ljava/util/Iterator;", vec![])?;
    while invoke(vm, iterator, "hasNext", "()Z", vec![])?.as_int() != 0 {
        let pair = invoke(vm, iterator, "next", "()Ljava/lang/Object;", vec![])?;
        put_pairs(vm, &[pair], args[1])?;
    }
    Ok(args[1])
}
fn array_to_map(vm: &mut Vm, args: &[JValue]) -> R {
    match vm.payload_of(args[0]) {
        Some(Native::Array(ArrayData::Obj(pairs))) if !args[1].is_null_ref() => {
            put_pairs(vm, &pairs, args[1])
        }
        _ => Err(npe(vm)),
    }
}
fn case_insensitive_order(vm: &mut Vm, _: &[JValue]) -> R {
    let field = FieldRef {
        class_desc: vm.intern("Ljava/lang/String;"),
        name: vm.intern("CASE_INSENSITIVE_ORDER"),
        ty: vm.intern("Ljava/util/Comparator;"),
    };
    vm.static_field_get(field).map_err(rethrow)
}

// MARK: LongRange iteration

/// Holds the next value, the last one and whether any is left, so a range
/// of any length costs only what is read from it.
fn long_iterator(vm: &mut Vm, args: &[JValue]) -> R {
    charge(vm, 1)?;
    let Some(Native::LongRange(first, last)) = vm.payload_of(args[0]) else {
        return Err(npe(vm));
    };
    let iterator = vm
        .alloc_native(LONG_ITERATOR, Native::Opaque)
        .map_err(NatErr::Fatal)?;
    vm.arena.objects[iterator.as_obj() as usize].fields = vec![
        JValue::Long(first),
        JValue::Long(last),
        JValue::Int(i32::from(first <= last)),
    ];
    Ok(iterator)
}
fn long_has_next(vm: &mut Vm, args: &[JValue]) -> R {
    charge(vm, 1)?;
    Ok(vm.arena.objects[args[0].as_obj() as usize].fields[2])
}
fn long_next(vm: &mut Vm, args: &[JValue]) -> R {
    charge(vm, 1)?;
    let fields = &mut vm.arena.objects[args[0].as_obj() as usize].fields;
    let (next, last, more) = (fields[0].as_long(), fields[1].as_long(), fields[2].as_int());
    if more == 0 {
        return Err(NatErr::Throw(vm.throwable_of(
            "Ljava/util/NoSuchElementException;",
            "The range has no more elements",
        )));
    }
    if next == last {
        fields[2] = JValue::Int(0);
    } else {
        fields[0] = JValue::Long(next + 1);
    }
    Ok(JValue::Long(next))
}
fn long_next_boxed(vm: &mut Vm, args: &[JValue]) -> R {
    let value = long_next(vm, args)?;
    super::method_reflection_compat::boxed(vm, value, "J")
}

// MARK: The app itself

fn package_manager(vm: &mut Vm, _: &[JValue]) -> R {
    charge(vm, 1)?;
    vm.alloc_native(PACKAGE_MANAGER, Native::Opaque)
        .map_err(NatErr::Fatal)
}
/// Extensions are only ever given the app's own ApplicationInfo. Manga
/// Boomers names the app it runs in to its website this way.
fn application_label(vm: &mut Vm, args: &[JValue]) -> R {
    charge(vm, 1)?;
    if args[1].is_null_ref() {
        return Err(npe(vm));
    }
    Ok(vm.alloc_string("AniNext"))
}

fn add_interface(vm: &mut Vm, class: &str, interface: &str) -> Result<(), JvmError> {
    let class = vm.ensure_class_by_desc(class)?;
    let interface = vm.ensure_class_by_desc(interface)?;
    if !vm.classes[class as usize].interfaces.contains(&interface) {
        vm.classes[class as usize].interfaces.push(interface);
    }
    Ok(())
}

pub(super) fn install(vm: &mut Vm) -> Result<(), JvmError> {
    let hex: [(&'static str, &'static str, NativeFn); 8] = [
        (
            "toHexString",
            "(BLkotlin/text/HexFormat;)Ljava/lang/String;",
            byte_hex,
        ),
        (
            "toHexString$default",
            "(BLkotlin/text/HexFormat;ILjava/lang/Object;)Ljava/lang/String;",
            byte_hex_default,
        ),
        (
            "toHexString",
            "(SLkotlin/text/HexFormat;)Ljava/lang/String;",
            short_hex,
        ),
        (
            "toHexString$default",
            "(SLkotlin/text/HexFormat;ILjava/lang/Object;)Ljava/lang/String;",
            short_hex_default,
        ),
        (
            "toHexString",
            "(ILkotlin/text/HexFormat;)Ljava/lang/String;",
            int_hex,
        ),
        (
            "toHexString$default",
            "(ILkotlin/text/HexFormat;ILjava/lang/Object;)Ljava/lang/String;",
            int_hex_default,
        ),
        (
            "toHexString",
            "(JLkotlin/text/HexFormat;)Ljava/lang/String;",
            long_hex,
        ),
        (
            "toHexString$default",
            "(JLkotlin/text/HexFormat;ILjava/lang/Object;)Ljava/lang/String;",
            long_hex_default,
        ),
    ];
    let calls: [(&'static str, &'static str, &'static str, bool, NativeFn); 11] = [
        (SELECTION, "component1", "()I", true, selection_index),
        (SELECTION, "component2", "()Z", true, selection_ascending),
        (
            "Lkotlin/collections/CollectionsKt;",
            "elementAt",
            "(Ljava/lang/Iterable;I)Ljava/lang/Object;",
            false,
            element_at,
        ),
        (
            MAPS,
            "toMap",
            "(Ljava/lang/Iterable;Ljava/util/Map;)Ljava/util/Map;",
            false,
            iterable_to_map,
        ),
        (
            MAPS,
            "toMap",
            "([Lkotlin/Pair;Ljava/util/Map;)Ljava/util/Map;",
            false,
            array_to_map,
        ),
        (
            PACKAGE_MANAGER,
            "getApplicationLabel",
            "(Landroid/content/pm/ApplicationInfo;)Ljava/lang/CharSequence;",
            true,
            application_label,
        ),
        (
            "Lkotlin/text/StringsKt;",
            "getCASE_INSENSITIVE_ORDER",
            "(Lkotlin/jvm/internal/StringCompanionObject;)Ljava/util/Comparator;",
            false,
            case_insensitive_order,
        ),
        (
            LONG_RANGE,
            "iterator",
            "()Ljava/util/Iterator;",
            true,
            long_iterator,
        ),
        (LONG_ITERATOR, "hasNext", "()Z", true, long_has_next),
        (LONG_ITERATOR, "nextLong", "()J", true, long_next),
        (
            LONG_ITERATOR,
            "next",
            "()Ljava/lang/Object;",
            true,
            long_next_boxed,
        ),
    ];
    let hex = hex
        .into_iter()
        .map(|(name, sig, f)| (HEX, name, sig, false, f));
    for (class, name, sig, instance, f) in calls.into_iter().chain(hex) {
        vm.register_native(NativeEntry {
            class,
            name,
            sig,
            instance,
            f,
        })?;
    }
    for class in [
        "Landroid/content/Context;",
        "Landroid/content/ContextWrapper;",
        "Landroid/app/Application;",
    ] {
        vm.register_native(NativeEntry {
            class,
            name: "getPackageManager",
            sig: "()Landroid/content/pm/PackageManager;",
            instance: true,
            f: package_manager,
        })?;
    }
    add_interface(vm, LONG_RANGE, "Ljava/lang/Iterable;")?;
    add_interface(vm, LONG_ITERATOR, "Ljava/util/Iterator;")?;
    // The jar itself stores and offers nothing, as in OkHttp. A client's
    // `cookieJar` choice does not reach the host, which keeps one session per
    // source and still sends that session's cookies to its own website.
    let jar = vm.alloc_native(COOKIES, Native::Opaque)?;
    super::multipart_compat::static_value(vm, COOKIES, "NO_COOKIES", COOKIES, jar)
}

#[cfg(test)]
mod tests {
    use super::*;
    use dexvm::vm::object::HexFormatState;

    fn vm() -> Vm {
        let mut vm = Vm::new(vec![], Box::new(std::io::sink())).unwrap();
        super::super::kotlin_runtime_compat::install(&mut vm).unwrap();
        super::super::catalog_gap_compat::install(&mut vm).unwrap();
        super::super::platform_gap_compat::install(&mut vm).unwrap();
        install(&mut vm).unwrap();
        vm
    }
    fn thrown(vm: &mut Vm, result: Result<JValue, JvmError>) -> String {
        let Err(JvmError::Uncaught(object)) = result else {
            panic!("Expected an exception, got {result:?}");
        };
        let class = vm.arena.objects[object as usize].class;
        let name = vm.classes[class as usize].descriptor;
        vm.str_of(name).to_owned()
    }

    #[test]
    fn whole_numbers_become_hex_like_kotlins() {
        let mut vm = vm();
        for (kind, value, expected) in [
            ("B", JValue::Int(-1), "ff"),
            ("B", JValue::Int(10), "0a"),
            ("S", JValue::Int(-2), "fffe"),
            ("I", JValue::Int(93), "0000005d"),
            ("I", JValue::Int(-1), "ffffffff"),
            ("I", JValue::Int(i32::MIN), "80000000"),
            ("J", JValue::Long(58), "000000000000003a"),
            ("J", JValue::Long(-1), "ffffffffffffffff"),
        ] {
            let sig =
                format!("({kind}Lkotlin/text/HexFormat;ILjava/lang/Object;)Ljava/lang/String;");
            let text = vm
                .invoke_static(
                    HEX,
                    "toHexString$default",
                    &sig,
                    vec![value, JValue::Null, JValue::Int(1), JValue::Null],
                )
                .unwrap();
            assert_eq!(vm.str_of_jvalue(text).as_deref(), Some(expected));
        }
        let upper = vm
            .alloc_native(
                "Lkotlin/text/HexFormat;",
                Native::HexFormat(HexFormatState {
                    uppercase: true,
                    byte_prefix: String::new(),
                    byte_separator: String::new(),
                }),
            )
            .unwrap();
        let sig = "(ILkotlin/text/HexFormat;)Ljava/lang/String;";
        let text = vm
            .invoke_static(HEX, "toHexString", sig, vec![JValue::Int(0xbeef), upper])
            .unwrap();
        assert_eq!(vm.str_of_jvalue(text).as_deref(), Some("0000BEEF"));
        let null = vm.invoke_static(HEX, "toHexString", sig, vec![JValue::Int(1), JValue::Null]);
        assert_eq!(thrown(&mut vm, null), "Ljava/lang/NullPointerException;");
    }

    #[test]
    fn a_sort_selection_comes_apart_in_order() {
        let mut vm = vm();
        let value = vm
            .alloc_native(
                SELECTION,
                Native::SortSelection {
                    index: 3,
                    ascending: true,
                },
            )
            .unwrap();
        let mut part = |name, sig| vm.invoke_virtual(value, name, sig).unwrap();
        assert_eq!(part("component1", "()I"), JValue::Int(3));
        assert_eq!(part("component2", "()Z"), JValue::Int(1));
    }

    #[test]
    fn long_ranges_iterate_to_their_end_without_overflow() {
        let mut vm = vm();
        let mut read = |first, last, limit| {
            let range = vm
                .alloc_native(LONG_RANGE, Native::LongRange(first, last))
                .unwrap();
            let iterator = vm
                .invoke_virtual(range, "iterator", "()Ljava/util/Iterator;")
                .unwrap();
            let mut values = vec![];
            while values.len() < limit
                && vm
                    .invoke_virtual(iterator, "hasNext", "()Z")
                    .unwrap()
                    .as_int()
                    != 0
            {
                let boxed = vm
                    .invoke_virtual(iterator, "next", "()Ljava/lang/Object;")
                    .unwrap();
                let Some(Native::LongBox(value)) = vm.payload_of(boxed) else {
                    panic!("Expected a java.lang.Long");
                };
                values.push(value);
            }
            if values.len() < limit {
                let past = vm.invoke_virtual(iterator, "next", "()Ljava/lang/Object;");
                assert_eq!(thrown(&mut vm, past), "Ljava/util/NoSuchElementException;");
            }
            values
        };
        assert_eq!(read(2, 4, 10), [2, 3, 4]);
        assert!(read(1, 0, 10).is_empty());
        assert_eq!(read(i64::MAX - 1, i64::MAX, 10), [i64::MAX - 1, i64::MAX]);
        assert_eq!(read(0, i64::MAX, 3), [0, 1, 2]);
    }

    #[test]
    fn element_at_reads_lists_and_other_iterables() {
        let mut vm = vm();
        let sig = "(Ljava/lang/Iterable;I)Ljava/lang/Object;";
        let class = "Lkotlin/collections/CollectionsKt;";
        let items = ["a", "b"].map(|s| vm.alloc_string(s)).to_vec();
        let list = vm
            .alloc_native("Ljava/util/ArrayList;", Native::List(items))
            .unwrap();
        let range = vm
            .alloc_native(LONG_RANGE, Native::LongRange(5, 7))
            .unwrap();
        let found = vm
            .invoke_static(class, "elementAt", sig, vec![list, JValue::Int(1)])
            .unwrap();
        assert_eq!(vm.str_of_jvalue(found).as_deref(), Some("b"));
        let found = vm
            .invoke_static(class, "elementAt", sig, vec![range, JValue::Int(2)])
            .unwrap();
        assert!(matches!(vm.payload_of(found), Some(Native::LongBox(7))));
        for (from, index) in [(list, 2), (list, -1), (range, 3), (range, -1)] {
            let past = vm.invoke_static(class, "elementAt", sig, vec![from, JValue::Int(index)]);
            assert_eq!(
                thrown(&mut vm, past),
                "Ljava/lang/IndexOutOfBoundsException;"
            );
        }
    }

    #[test]
    fn pairs_go_into_the_callers_own_map() {
        let mut vm = vm();
        let [a, b, c, old, one, two, three] =
            ["a", "b", "c", "old", "1", "2", "3"].map(|s| vm.alloc_string(s));
        let pairs = [(b, one), (c, two), (a, three)].map(|(key, value)| {
            vm.alloc_native("Lkotlin/Pair;", Native::Pair(key, value))
                .unwrap()
        });
        let list = vm
            .alloc_native("Ljava/util/ArrayList;", Native::List(pairs.to_vec()))
            .unwrap();
        let array = vm
            .alloc_native(
                "[Lkotlin/Pair;",
                Native::Array(ArrayData::Obj(pairs.to_vec())),
            )
            .unwrap();
        for (from, sig) in [
            (list, "(Ljava/lang/Iterable;Ljava/util/Map;)Ljava/util/Map;"),
            (array, "([Lkotlin/Pair;Ljava/util/Map;)Ljava/util/Map;"),
        ] {
            let map = vm
                .alloc_native("Ljava/util/LinkedHashMap;", Native::Map(vec![(a, old)]))
                .unwrap();
            let result = vm
                .invoke_static(MAPS, "toMap", sig, vec![from, map])
                .unwrap();
            assert_eq!(result, map);
            // A key that was there keeps its place and takes the new value.
            let Some(Native::Map(entries)) = vm.payload_of(map) else {
                panic!("Expected a map");
            };
            let text: Vec<_> = entries
                .iter()
                .map(|(k, v)| vm.str_of_jvalue(*k).unwrap() + &vm.str_of_jvalue(*v).unwrap())
                .collect();
            assert_eq!(text, ["a3", "b1", "c2"]);
            let null = vm.invoke_static(MAPS, "toMap", sig, vec![from, JValue::Null]);
            assert_eq!(thrown(&mut vm, null), "Ljava/lang/NullPointerException;");
        }
    }

    #[test]
    fn the_app_gives_its_own_name() {
        let mut vm = vm();
        super::super::android_data_compat::install(&mut vm).unwrap();
        let app = vm
            .alloc_native("Landroid/app/Application;", Native::Opaque)
            .unwrap();
        let manager = vm
            .invoke_virtual(
                app,
                "getPackageManager",
                "()Landroid/content/pm/PackageManager;",
            )
            .unwrap();
        let info = vm
            .invoke_virtual(
                app,
                "getApplicationInfo",
                "()Landroid/content/pm/ApplicationInfo;",
            )
            .unwrap();
        let sig = "(Landroid/content/pm/ApplicationInfo;)Ljava/lang/CharSequence;";
        let label = vm
            .invoke_virtual_args(manager, "getApplicationLabel", sig, vec![info])
            .unwrap();
        assert_eq!(vm.str_of_jvalue(label).as_deref(), Some("AniNext"));
        let null = vm.invoke_virtual_args(manager, "getApplicationLabel", sig, vec![JValue::Null]);
        assert_eq!(thrown(&mut vm, null), "Ljava/lang/NullPointerException;");
    }

    #[test]
    fn kotlins_case_insensitive_order_is_javas() {
        let mut vm = vm();
        let order = vm
            .invoke_static(
                "Lkotlin/text/StringsKt;",
                "getCASE_INSENSITIVE_ORDER",
                "(Lkotlin/jvm/internal/StringCompanionObject;)Ljava/util/Comparator;",
                vec![JValue::Null],
            )
            .unwrap();
        let (a, b) = (vm.alloc_string("Same"), vm.alloc_string("sAME"));
        let result = vm
            .invoke_virtual_args(
                order,
                "compare",
                "(Ljava/lang/Object;Ljava/lang/Object;)I",
                vec![a, b],
            )
            .unwrap();
        assert_eq!(result, JValue::Int(0));
    }

    #[test]
    fn the_empty_cookie_jar_offers_nothing() {
        let mut vm = vm();
        let field = FieldRef {
            class_desc: vm.intern(COOKIES),
            name: vm.intern("NO_COOKIES"),
            ty: vm.intern(COOKIES),
        };
        let jar = vm.static_field_get(field).unwrap();
        vm.gc(&[]);
        let cookies = vm
            .invoke_virtual_args(
                jar,
                "loadForRequest",
                "(Lokhttp3/HttpUrl;)Ljava/util/List;",
                vec![JValue::Null],
            )
            .unwrap();
        assert!(matches!(vm.payload_of(cookies), Some(Native::List(v)) if v.is_empty()));
    }
}
