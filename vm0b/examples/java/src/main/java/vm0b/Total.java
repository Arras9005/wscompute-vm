package vm0b;

import java.util.Arrays;

public final class Total {
    public static int sum(int... values) {
        return Arrays.stream(values).sum();
    }
}
