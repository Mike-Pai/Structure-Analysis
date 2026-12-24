package com.mikepai.structureanalysis.core;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Objects;

/**
 * 建立不可變清單的小工具。
 *
 * <p>刻意不用 {@code List.of}、{@code List.copyOf}：這些 API 在較舊的 Android 版本上不存在，
 * 這個模組之後要直接給 Android App 使用。
 */
final class ImmutableLists {

    private ImmutableLists() {
    }

    /** 複製成不可變清單；來源或其中任何元素為 {@code null} 時丟出 {@link NullPointerException}。 */
    static <T> List<T> copyOf(List<? extends T> source, String name) {
        Objects.requireNonNull(source, name);
        List<T> copy = new ArrayList<>(source.size());
        for (T item : source) {
            copy.add(Objects.requireNonNull(item, name + " 不可包含 null"));
        }
        return Collections.unmodifiableList(copy);
    }

    /** 由固定的幾個元素建立不可變清單。 */
    @SafeVarargs
    static <T> List<T> of(T... items) {
        List<T> list = new ArrayList<>(items.length);
        for (T item : items) {
            list.add(item);
        }
        return Collections.unmodifiableList(list);
    }
}
