package edu.sca.lab;

import org.junit.Test;
import static org.junit.Assert.assertEquals;

public class ConfigurationDemoTest {
    @Test
    public void simpleConfigurationWorks() {
        assertEquals("Hello, student!", ConfigurationDemo.greeting("student"));
    }

    @Test(expected = IllegalArgumentException.class)
    public void blankNameIsRejected() {
        ConfigurationDemo.greeting(" ");
    }
}
