package app.skynet.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class RuleEngineTest {
    private val engine = RuleEngine()

    @Test
    fun previewAcceptsOnlyNumericIpv6AndNeverLooksUpNames() {
        val matcher = IPAddressMatcher
        assertEquals(IPAddressMatcher.IPv6Address(0uL, 1uL), matcher.parseIPv6("::1"))
        assertEquals(matcher.parseIPv6("2001:db8:0:0:0:0:0:5"), matcher.parseIPv6("2001:DB8::5"))
        assertEquals(matcher.parseIPv6("::ffff:c000:201"), matcher.parseIPv6("::ffff:192.0.2.1"))
        for (target in listOf("localhost", "example.invalid", "1::2::3", ":::", "1:2:3", "abcd::xyz", "1:2:3:4:5:6:7:8::")) {
            assertNull(target, matcher.parseIPv6(target))
        }
        val rules = listOf(RoutingRule(type = RuleType.IpCidr6, value = "::/0", policy = RulePolicy.Reject))
        assertEquals(RulePolicy.Direct, engine.evaluate("localhost", rules).policy)
        assertEquals(RulePolicy.Reject, engine.evaluate("https://[2001:db8::5]:443/path", rules).policy)
    }

    @Test
    fun domainExactSuffixAndKeywordMatching() {
        val rules = listOf(
            RoutingRule(type = RuleType.Domain, value = "exact.example.com", policy = RulePolicy.Direct),
            RoutingRule(type = RuleType.DomainSuffix, value = "example.com", policy = RulePolicy.Proxy),
            RoutingRule(type = RuleType.DomainKeyword, value = "tracker", policy = RulePolicy.Reject),
            RoutingRule(type = RuleType.Final, policy = RulePolicy.Direct)
        )
        assertEquals(RulePolicy.Direct, engine.evaluate("EXACT.EXAMPLE.COM", rules).policy)
        assertEquals(RuleType.Domain, engine.evaluate("EXACT.EXAMPLE.COM", rules).matchedRule?.type)
        assertEquals(RulePolicy.Proxy, engine.evaluate("api.example.com", rules).policy)
        assertEquals(RuleType.Final, engine.evaluate("notexample.com", rules).matchedRule?.type)
        assertEquals(RulePolicy.Reject, engine.evaluate("https://sub.AdTracker-CDN.net:443/pixel", rules).policy)
    }

    @Test
    fun ipv4AndIpv6CidrMatching() {
        val rules = listOf(
            RoutingRule(type = RuleType.IpCidr, value = "192.168.0.0/16", policy = RulePolicy.Direct),
            RoutingRule(type = RuleType.IpCidr, value = "172.16.0.0/12", policy = RulePolicy.Direct),
            RoutingRule(type = RuleType.IpCidr, value = "203.0.113.42/32", policy = RulePolicy.Reject),
            RoutingRule(type = RuleType.IpCidr6, value = "fc00::/7", policy = RulePolicy.Direct),
            RoutingRule(type = RuleType.IpCidr6, value = "2001:db8:abcd::/48", policy = RulePolicy.Proxy),
            RoutingRule(type = RuleType.Final, policy = RulePolicy.Proxy)
        )
        assertEquals(RulePolicy.Direct, engine.evaluate("192.168.42.9", rules).policy)
        assertEquals(RulePolicy.Direct, engine.evaluate("172.31.255.1", rules).policy)
        assertEquals(RuleType.Final, engine.evaluate("172.32.0.1", rules).matchedRule?.type)
        assertEquals(RulePolicy.Reject, engine.evaluate("203.0.113.42", rules).policy)
        assertEquals(RulePolicy.Direct, engine.evaluate("fd12:3456::1", rules).policy)
        assertEquals(RuleType.IpCidr6, engine.evaluate("2001:db8:abcd:0001::5", rules).matchedRule?.type)
    }

    @Test
    fun geoIpAndDisabledRules() {
        val rules = listOf(
            RoutingRule(type = RuleType.DomainSuffix, value = "google.com", policy = RulePolicy.Reject, isEnabled = false),
            RoutingRule(type = RuleType.DomainSuffix, value = "google.com", policy = RulePolicy.Proxy),
            RoutingRule(type = RuleType.GeoIP, value = "LAN", policy = RulePolicy.Direct),
            RoutingRule(type = RuleType.GeoIP, value = "CN", policy = RulePolicy.Direct),
            RoutingRule(type = RuleType.Final, policy = RulePolicy.Proxy)
        )
        assertEquals(RulePolicy.Proxy, engine.evaluate("www.google.com", rules).policy)
        assertEquals(RulePolicy.Direct, engine.evaluate("10.0.1.5", rules).policy)
        assertEquals(RulePolicy.Direct, engine.evaluate("223.5.5.5", rules).policy)
        assertEquals(RulePolicy.Direct, engine.evaluate("example.cn", rules).policy)
        assertEquals(RulePolicy.Proxy, engine.evaluate("8.8.8.8", rules).policy)
    }

    @Test
    fun globalRoutingModesOverrideRules() {
        val rules = ConfigParser.defaultRules
        assertEquals(RulePolicy.Reject, engine.evaluate("ads.doubleclick.net", rules, RoutingMode.Config).policy)
        assertEquals(RulePolicy.Direct, engine.evaluate("ads.doubleclick.net", rules, RoutingMode.Direct).policy)
        assertEquals(RulePolicy.Proxy, engine.evaluate("192.168.1.1", rules, RoutingMode.Proxy).policy)
        assertEquals(RulePolicy.Direct, engine.evaluate("api.github.com", rules, RoutingMode.Scene, ScenePreset.HomeWiFi).policy)
        assertEquals(RulePolicy.Proxy, engine.evaluate("192.168.1.1", rules, RoutingMode.Scene, ScenePreset.PublicWiFi).policy)
    }
}
