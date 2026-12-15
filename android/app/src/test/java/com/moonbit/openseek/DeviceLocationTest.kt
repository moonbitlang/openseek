package com.moonbit.openseek

import android.location.LocationManager
import android.os.Build
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DeviceLocationTest {
    @Test fun parsesDesiredAccuracyWithPreciseDefault() {
        assertEquals(LocationAccuracy.PRECISE, LocationAccuracy.parse(null))
        assertEquals(LocationAccuracy.PRECISE, LocationAccuracy.parse(""))
        assertEquals(LocationAccuracy.PRECISE, LocationAccuracy.parse("{}"))
        assertEquals(LocationAccuracy.PRECISE, LocationAccuracy.parse("""{"desired_accuracy":"precise"}"""))
        assertEquals(LocationAccuracy.APPROXIMATE, LocationAccuracy.parse("""{"desired_accuracy":"approximate"}"""))
        assertEquals(LocationAccuracy.PRECISE, LocationAccuracy.parse("""{"desired_accuracy":"unknown"}"""))
        assertEquals(LocationAccuracy.PRECISE, LocationAccuracy.parse("not-json"))
    }

    @Test fun buildsChineseFormattedAddressWithoutDuplicateMunicipalityOrStreet() {
        val place = PlaceSummary.build(
            country = "中国",
            province = "上海市",
            city = "上海市",
            district = "徐汇区",
            street = "虹梅路1801号",
            neighborhood = "漕河泾开发区",
        )
        assertEquals("上海市徐汇区虹梅路1801号漕河泾开发区", place?.formattedAddress)

        val duplicateStreet = PlaceSummary.build(
            country = "中国",
            province = "北京市",
            city = "北京市",
            district = "朝阳区",
            street = "三里屯路",
            neighborhood = "三里屯路",
        )
        assertNull(duplicateStreet?.neighborhood)
        assertEquals("北京市朝阳区三里屯路", duplicateStreet?.formattedAddress)

        val englishLocalePlace = PlaceSummary.build(
            country = "China",
            province = "Shang Hai Shi",
            city = "Shang Hai Shi",
            district = "Huang Pu Qu",
            street = "Nan Jing Dong Lu",
            neighborhood = null,
        )
        assertEquals("Shang Hai Shi, Huang Pu Qu, Nan Jing Dong Lu", englishLocalePlace?.formattedAddress)
    }

    @Test fun candidateProvidersUseCoarsenedGpsOnAndroid12AndExcludeGpsPre12WithoutFine() {
        val coarsePre12 = DeviceLocationProtocol.candidateProviders(
            hasFinePermission = false,
            sdkInt = Build.VERSION_CODES.R,
        )
        assertEquals(listOf(LocationManager.NETWORK_PROVIDER), coarsePre12)

        val coarseAndroid12 = DeviceLocationProtocol.candidateProviders(
            hasFinePermission = false,
            sdkInt = Build.VERSION_CODES.S,
        )
        assertEquals(
            listOf(
                LocationManager.FUSED_PROVIDER,
                LocationManager.NETWORK_PROVIDER,
                LocationManager.GPS_PROVIDER,
            ),
            coarseAndroid12,
        )

        val fineAndroid12 = DeviceLocationProtocol.candidateProviders(
            hasFinePermission = true,
            sdkInt = Build.VERSION_CODES.S,
        )
        assertEquals(
            listOf(
                LocationManager.FUSED_PROVIDER,
                LocationManager.NETWORK_PROVIDER,
                LocationManager.GPS_PROVIDER,
            ),
            fineAndroid12,
        )
    }

    @Test fun encodesStructuredOkAndFailurePayloadsAndEnvelope() {
        val place = PlaceSummary.build(
            country = "中国",
            province = "广东省",
            city = "深圳市",
            district = "南山区",
            street = "科技南十二路",
            neighborhood = "万象天地",
        )
        val okRaw = DeviceLocationProtocol.okReply(
            latitude = 22.5415,
            longitude = 113.9544,
            accuracyMeters = 18.5,
            capturedAtIso = "2026-12-14T04:00:00Z",
            place = place,
        )
        val ok = JSONObject(okRaw)
        assertEquals("ok", ok.getString("status"))
        assertEquals("WGS84", ok.getString("coordinate_system"))
        assertEquals(18.5, ok.getDouble("accuracy_meters"), 0.001)
        assertEquals("广东省深圳市南山区科技南十二路万象天地", ok.getJSONObject("place").getString("formatted_address"))

        val deniedRaw = DeviceLocationProtocol.failureReply(
            status = "denied",
            canOpenSettings = true,
            message = "Location permission was denied.",
        )
        val denied = JSONObject(deniedRaw)
        assertEquals("denied", denied.getString("status"))
        assertTrue(denied.getBoolean("can_open_settings"))

        val envelope = JSONObject(DeviceLocationProtocol.envelope("req-1", deniedRaw))
        assertEquals("req-1", envelope.getString("id"))
        assertFalse(envelope.getString("reply").isEmpty())
    }
}
