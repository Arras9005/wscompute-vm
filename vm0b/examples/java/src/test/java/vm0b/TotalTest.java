package vm0b;

import static org.junit.jupiter.api.Assertions.assertEquals;
import org.junit.jupiter.api.Test;

class TotalTest {
    @Test
    void sumsSignedIntegers() {
        assertEquals(5, Total.sum(2, -1, 4));
    }
}
