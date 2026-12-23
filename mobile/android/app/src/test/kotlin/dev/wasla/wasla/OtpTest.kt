package dev.wasla.wasla

import dev.wasla.wasla.core.Otp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class OtpTest {
    @Test fun findsCodes() {
        assertEquals("482913", Otp.find("Your verification code is 482913. Do not share it."))
        assertEquals("482913", Otp.find("482913 is your Instagram code"))
        assertEquals("123456", Otp.find("G-123456 is your Google verification code."))
        assertEquals("123456", Otp.find("Your WhatsApp code: 123-456"))
        assertEquals("7781", Otp.find("رمز التحقق الخاص بك هو ٧٧٨١"))
        assertEquals("904512", Otp.find("استخدم الرقم السري 904512 لإتمام عملية بقيمة 1500 جنيه على بطاقة تنتهي بـ 4321"))
        assertEquals("661204", Otp.find("OTP for EGP 2500.00 on card ending 1234 is 661204"))
    }
    @Test fun leavesOtherNumbersAlone() {
        assertNull(Otp.find("Your order 48291 has shipped"))
        assertNull(Otp.find("تم خصم 2500 جنيه من حساب رقم 4321"))
        assertNull(Otp.find("Use promo code 2027 for your next ride"))
        assertNull(Otp.find("Enter the code we sent to +201001234567"))
        assertNull(Otp.find("Your code expires on 23/12/2026"))
        assertNull(Otp.find("Sensitive notification content hidden"))
        assertNull(Otp.find("Call me at 5"))
    }
}
