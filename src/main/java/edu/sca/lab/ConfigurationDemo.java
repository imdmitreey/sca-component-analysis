package edu.sca.lab;

import org.apache.commons.configuration2.PropertiesConfiguration;

public final class ConfigurationDemo {
    private ConfigurationDemo() {}

    public static String greeting(String name) {
        if (name == null || name.isBlank()) {
            throw new IllegalArgumentException("name must be present");
        }
        PropertiesConfiguration configuration = new PropertiesConfiguration();
        configuration.addProperty("greeting.prefix", "Hello");
        return configuration.getString("greeting.prefix") + ", " + name + "!";
    }

    public static void main(String[] args) {
        String name = args.length == 0 ? "student" : args[0];
        System.out.println(greeting(name));
    }
}
