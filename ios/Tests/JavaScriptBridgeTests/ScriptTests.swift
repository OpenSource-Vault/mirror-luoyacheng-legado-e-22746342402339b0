import XCTest
import Foundation
import JavaScriptRuntime
import JavaScriptBridge
import JavaCompat
import ZIPFoundation
import SigmaCore

final class ScriptTests:XCTestCase {
    func testEvaluation() async throws {
        let runtime=ScriptRuntime()
        let value=try await runtime.evaluate("({name:'阅读', count: 1+2, list:[true,null]})")
        XCTAssertEqual(value,.object(["name":.string("阅读"),"count":.integer(3),"list":.array([.bool(true),.null])]))
    }
    func testFreshScope() async throws {
        let runtime=ScriptRuntime()
        _=try await runtime.evaluate("globalThis.secret=42")
        let value=try await runtime.evaluate("typeof secret")
        XCTAssertEqual(value,.string("undefined"))
    }
    func testInterruptAndRecovery() async throws {
        let runtime=ScriptRuntime()
        do {
            _=try await runtime.evaluate("while(true){}",limits:ScriptLimits(milliseconds:100))
            XCTFail("expected interrupt")
        } catch ScriptFailure.interrupted {}
        let result=try await runtime.evaluate("2+2")
        XCTAssertEqual(result,.integer(4))
    }
    func testNoPrivilegedGlobals() async throws {
        let value=try await ScriptRuntime().evaluate("[typeof std,typeof os,typeof fetch,typeof require,typeof setTimeout,typeof Worker]",utilities:JavaUtilityBridge())
        XCTAssertEqual(value,.array(Array(repeating:.string("undefined"),count:6)))
    }
    func testJavaBigIntegerAndAESCompatibility()async throws{
        let code = """
        const B=Packages.java.math.BigInteger;
        const x=new B('ff',16), y=new B([-1]), negative=new B(-1,[1,0]);
        const C=Packages.javax.crypto.Cipher, K=Packages.javax.crypto.spec.SecretKeySpec, I=Packages.javax.crypto.spec.IvParameterSpec;
        const key=new K(java.hexDecodeToByteArray('000102030405060708090a0b0c0d0e0f'),'AES');
        const enc=C.getInstance('AES/ECB/NoPadding');enc.init(C.ENCRYPT_MODE,key);
        const raw=enc.doFinal(java.hexDecodeToByteArray('00112233445566778899aabbccddeeff'));
        const dec=C.getInstance('AES/ECB/NoPadding');dec.init(C.DECRYPT_MODE,key);
        const hex=b=>b.map(x=>(x&255).toString(16).padStart(2,'0')).join('');
        const iv=new I(new Array(16).fill(0)),cbc=C.getInstance('AES/CBC/PKCS5Padding');
        cbc.init(C.ENCRYPT_MODE,key,iv);const encrypted=cbc.doFinal(java.strToBytes('阅读'));
        cbc.init(C.DECRYPT_MODE,key,iv);
        [x.toString(),x.toByteArray(),y.toString(),negative.toByteArray(),new B('4').modPow(new B('13'),new B('497')).toString(),
         new B('-7').remainder(new B('3')).toString(),new B('-7').mod(new B('3')).toString(),hex(raw),hex(dec.doFinal(raw)),java.bytesToStr(cbc.doFinal(encrypted))]
        """
        let result=try await ScriptRuntime().evaluate(code,utilities:JavaUtilityBridge())
        XCTAssertEqual(result,.array([.string("255"),.array([.integer(0),.integer(-1)]),.string("-1"),.array([.integer(-1),.integer(0)]),.string("445"),.string("-1"),.string("2"),.string("69c4e0d86a7b0430d8cdb78070b4c55a"),.string("00112233445566778899aabbccddeeff"),.string("阅读")]))
        for code in ["new Packages.java.math.BigInteger('1').shiftLeft(5000)","Packages.javax.crypto.Cipher.getInstance('RSA')","new Packages.javax.crypto.spec.SecretKeySpec([1,2,3],'AES')"]{
            do{_ = try await ScriptRuntime().evaluate(code,utilities:JavaUtilityBridge());XCTFail("unsupported or oversized crypto")}catch{}
        }
    }
    func testAllowlistedJavaClasses()async throws{
        let code = #"const J=Packages.java;const s=new J.lang.String([-28,-72,-83]);const a=new J.util.ArrayList();a.add('a');a.add('b');a.set(1,'c');const m=new J.util.HashMap();m.put('x',a.get(1));const d=J.security.MessageDigest.getInstance('SHA-256');d.update([97]);const b=d.digest([98,99]);[s.toString(),s.getBytes(),a.size(),m.get('x'),J.util.Base64.getEncoder().encodeToString([-1,0]),J.util.Base64.getDecoder().decode('/wA='),b.map(x=>(x&255).toString(16).padStart(2,'0')).join(''),typeof J.io,typeof J.net,typeof J.lang.Class]"#
        let result=try await ScriptRuntime().evaluate(code,utilities:JavaUtilityBridge())
        XCTAssertEqual(result,.array([.string("中"),.array([.integer(-28),.integer(-72),.integer(-83)]),.integer(2),.string("c"),.string("/wA="),.array([.integer(-1),.integer(0)]),.string("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),.string("undefined"),.string("undefined"),.string("undefined")]))
    }
    func testJavaBridge() async throws {
        let runtime=ScriptRuntime()
        let value=try await runtime.evaluate(#"[java.base64Decode(java.base64Encode("中文")),java.hexEncodeToString("abc"),java.encodeURI("a &中"),java.bytesToStr(java.strToBytes("阅读"))]"#,utilities:JavaUtilityBridge())
        XCTAssertEqual(value,.array([.string("中文"),.string("616263"),.string("a+%26%E4%B8%AD"),.string("阅读")]))
    }
    func testOriginalBlankBase64ByteArrayContract()async throws{
        let result=try await ScriptRuntime().evaluate(#"[java.base64DecodeToByteArray(null),java.base64DecodeToByteArray('  '),java.base64DecodeToByteArray('YQ=='),java.base64DecodeToByteArray('YQ',2)]"#,utilities:JavaUtilityBridge())
        XCTAssertEqual(result,.array([.null,.null,.array([.integer(97)]),.array([.integer(97)])]))
        do{_ = try await ScriptRuntime().evaluate("java.base64DecodeToByteArray('a')",utilities:JavaUtilityBridge());XCTFail("invalid base64")}catch{}
    }
    func testOriginalFormEncodingOverloads()async throws{
        let result=try await ScriptRuntime().evaluate(#"[java.encodeURI('a 中+'),java.encodeURI('a中 文','UTF-16BE'),java.encodeURI('a中 文','UTF-16'),java.encodeURI('a中 文','UTF-16LE'),java.encodeURI('abc','invalid-charset-name'),java.encodeURI('é','ISO-8859-1')]"#,utilities:JavaUtilityBridge())
        XCTAssertEqual(result,.array([.string("a+%E4%B8%AD%2B"),.string("a%4E%2D+%65%87"),.string("a%FE%FF%4E%2D+%FE%FF%65%87"),.string("a%2D%4E+%87%65"),.string(""),.string("%E9")]))
    }
    func testEncodingOverloadVectors()async throws{
        let value=try await ScriptRuntime().evaluate(#"[java.strToBytes('A','UTF-16'),java.strToBytes('','UTF-16'),java.bytesToStr([0,65],'UTF-16'),java.bytesToStr([-1,-2,65,0],'UTF-16'),java.bytesToStr([-1]),java.base64Decode('/w==',0),java.base64Decode('6Q==','ISO-8859-1'),java.base64Encode('a',3),java.base64Encode('a',4),java.hexDecodeToByteArray('FF00'),java.hexDecodeToString(''),java.hexEncodeToString('')]"#,utilities:JavaUtilityBridge())
        XCTAssertEqual(value,.array([.array([.integer(-2),.integer(-1),.integer(0),.integer(65)]),.array([]),.string("A"),.string("A"),.string("�"),.string("�"),.string("é"),.string("YQ"),.string("YQ==\r\n"),.array([.integer(-1),.integer(0)]),.string(""),.string("")]))
    }
    func testEncodingOverloadRejections()throws{
        let bridge=JavaUtilityBridge()
        for call in [#"["base64Encode",["a",2,0]]"#,#"["base64Decode",["YQ==",0,0]]"#,#"["hexEncodeToString",["a","extra"]]"#,#"["strToBytes",[null]]"#,#"["bytesToStr",[[256]]]"#]{
            let result=try JSONDecoder().decode(JSONValue.self,from:Data(bridge.invoke(call).utf8))
            guard case .object(let fields)=result else{XCTFail("invalid envelope");continue}
            XCTAssertEqual(fields["ok"],.bool(false))
        }
        XCTAssertThrowsError(try JavaUtilities.javaBytes(String(repeating:"x",count:JavaUtilities.maxInput+1)))
        XCTAssertThrowsError(try JavaUtilities.javaText(Data(repeating:65,count:JavaUtilities.maxInput+1)))
    }
    func testZipTextCharset()throws{
        XCTAssertEqual(try JavaUtilities.zipText(Data([0xEF,0xBB,0xBF,65])),"A")
        XCTAssertEqual(try JavaUtilities.zipText(Data([0xFF,0xFE,65,0])),"A")
        XCTAssertEqual(try JavaUtilities.zipText(Data([0xE9]),charset:"ISO-8859-1"),"é")
    }
    func testLocalZIPBridge()async throws{
        let archive=try Archive(accessMode:.create),data=Data("abc".utf8)
        try archive.addEntry(with:"dir/a.txt",type:.file,uncompressedSize:Int64(data.count),compressionMethod:.none){position,size in
            let start=Int(position);return data.subdata(in:start..<min(start+size,data.count))
        }
        let hex=JavaUtilities.hex(try XCTUnwrap(archive.data))
        XCTAssertEqual(try JavaUtilities.zipContent(hex,path:"dir/a.txt"),data)
        XCTAssertThrowsError(try JavaUtilities.zipContent(hex,path:"../a.txt"))
        XCTAssertThrowsError(try JavaUtilities.zipContent(hex,path:"missing"))
        let result=try await ScriptRuntime().evaluate("java.bytesToStr(java.getZipByteArrayContent('"+hex+"','dir/a.txt'))",utilities:JavaUtilityBridge())
        XCTAssertEqual(result,.string("abc"))
    }
    func testChapterNumberContract()async throws{
        let result=try await ScriptRuntime().evaluate(#"['前言','第１２章 标题','第十二章 标题','第一千零二十五章','第一千二章','第一零二五章','第未知章','第一章 第二章',null].map(x=>java.toNumChapter(x))"#,utilities:JavaUtilityBridge())
        XCTAssertEqual(result,.array([.string("前言"),.string("第12章"),.string("第12章"),.string("第1025章"),.string("第1200章"),.string("第1025章"),.string("第-1章"),.string("第1章"),.null]))
        XCTAssertEqual(try JavaUtilities.toNumChapter("第九十九亿章"),"第-1章")
    }
    func testJavaURLContract()async throws{
        let value=try await ScriptRuntime().evaluate(#"java.toURL('../book?q=a+b&q=%E4%B8%AD&flag&x=1%2F2','https://example.test:443/a/page')"#,utilities:JavaUtilityBridge())
        XCTAssertEqual(value,.object(["host":.string("example.test"),"origin":.string("https://example.test:443"),"pathname":.string("/book"),"searchParams":.object(["q":.string("中"),"x":.string("1/2")])]))
        XCTAssertThrowsError(try JavaUtilities.urlFields("file:///tmp/x"))
        XCTAssertThrowsError(try JavaUtilities.urlFields("https://user:pass@example.test"))
        XCTAssertNil(try JavaUtilities.urlFields("https://example.test").searchParams)
    }
    func testBundledCryptoJSKnownVectors()async throws{
        let runtime=ScriptRuntime()
        let result=try await runtime.evaluate("""
        const key=CryptoJS.enc.Hex.parse('000102030405060708090a0b0c0d0e0f');
        const plain=CryptoJS.enc.Hex.parse('00112233445566778899aabbccddeeff');
        const cipher=CryptoJS.AES.encrypt(plain,key,{mode:CryptoJS.mode.ECB,padding:CryptoJS.pad.NoPadding});
        [CryptoJS.MD5('abc').toString(),CryptoJS.SHA256('abc').toString(),cipher.ciphertext.toString(),
         CryptoJS.AES.decrypt(cipher,key,{mode:CryptoJS.mode.ECB,padding:CryptoJS.pad.NoPadding}).toString()]
        """)
        XCTAssertEqual(result,.array([.string("900150983cd24fb0d6963f7d28e17f72"),.string("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),.string("69c4e0d86a7b0430d8cdb78070b4c55a"),.string("00112233445566778899aabbccddeeff")]))
        let random=try await runtime.evaluate("const a=CryptoJS.lib.WordArray.random(17);const b=CryptoJS.lib.WordArray.random(17);[a.sigBytes,a.toString().length,a.toString()!==b.toString(),typeof require,typeof fetch]")
        XCTAssertEqual(random,.array([.integer(17),.integer(34),.bool(true),.string("undefined"),.string("undefined")]))
        do{_ = try await runtime.evaluate("CryptoJS.lib.WordArray.random(262145)");XCTFail("random budget")}catch{}
    }
    func testCryptoAvailableInLibraryAndFreshContext()async throws{
        let runtime=ScriptRuntime()
        let value=try await runtime.evaluate("decorate('abc')",library:"function decorate(x){return CryptoJS.MD5(x).toString()}")
        XCTAssertEqual(value,.string("900150983cd24fb0d6963f7d28e17f72"))
        _=try await runtime.evaluate("CryptoJS.custom=123")
        let fresh=try await runtime.evaluate("typeof CryptoJS.custom")
        XCTAssertEqual(fresh,.string("undefined"))
    }
    func testDigestAndHmacBridge()async throws{
        let value=try await ScriptRuntime().evaluate(#"[java.md5Encode16('abc'),java.digestHex('abc','SHA-256'),java.digestBase64Str('abc','MD5'),java.HMacHex('The quick brown fox jumps over the lazy dog','HmacSHA256','key')]"#,utilities:JavaUtilityBridge())
        XCTAssertEqual(value,.array([.string("3cd24fb0d6963f7d"),.string("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),.string("kAFQmDzST7DWlj99KOF/cg=="),.string("f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8")]))
        XCTAssertThrowsError(try JavaUtilities.digest("abc",algorithm:"unsupported"))
    }
    func testErrorsAndPromise() async throws {
        let runtime=ScriptRuntime()
        for script in ["throw new Error('test')","Promise.resolve(1)","java.ajax('https://example.test')","java.hexDecodeToString('zzz')"] {
            do { _=try await runtime.evaluate(script,utilities:JavaUtilityBridge()); XCTFail("expected failure: \(script)") }
            catch {}
        }
    }
    func testUtilityVectors() throws {
        XCTAssertEqual(try JavaUtilities.base64Encode("a"),"YQ==")
        XCTAssertEqual(try JavaUtilities.base64Encode("a",flags:3),"YQ")
        XCTAssertEqual(try JavaUtilities.text(JavaUtilities.base64Bytes("YQ")),"a")
        XCTAssertEqual(try JavaUtilities.formEncode("a b+*~"),"a+b%2B*%7E")
        XCTAssertEqual(try JavaUtilities.convertChinese("閱讀",simplified:true),"阅读")
        XCTAssertEqual(try JavaUtilities.formatTime(0,pattern:"yyyy-MM-dd HH:mm",offsetMilliseconds:28_800_000),"1970-01-01 08:00")
        XCTAssertEqual(try JavaUtilities.md5("abc"),"900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(try JavaUtilities.sha256("abc"),"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertThrowsError(try JavaUtilities.unhex("abc"))
        XCTAssertThrowsError(try JavaUtilities.base64Bytes("!"))
    }
    func testSourceLimit() async throws {
        do { _=try await ScriptRuntime().evaluate(String(repeating:"x",count:65537)); XCTFail("expected limit") }
        catch ScriptFailure.limit {}
    }
}
