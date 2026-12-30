// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import MonoNative

final class ServicesContractsTests: XCTestCase {
    func testAppInstallSchemaDoesNotLoseProtectedOrDisabledFields(){
        let schema: [SvcData] = [
            ["key":"PORT","type":"number","edit":true,"value":8000],
            ["key":"TOKEN","type":"password","edit":false,"value":"fixture-only"],
            ["key":"EXT","multiple":true,"value":["A"]]
        ]
        let shown=AppWire.fields(schema,existing:true)
        XCTAssertEqual(shown.map(\.id),["p:PORT","p:EXT"])
        let body=AppWire.params(["p:PORT":9000,"p:EXT":"A, B"],schema:schema,existing:true)
        XCTAssertEqual(body["PORT"] as? Int,9000)
        XCTAssertEqual(body["TOKEN"] as? String,"fixture-only")
        XCTAssertEqual(body["EXT"] as? [String],["A","B"])
    }
    func testApplicationQueriesAreDifferent(){
        let installed=AppWire.search(3,"db",installed:true,updates:true)
        XCTAssertEqual(installed["sync"] as? Bool,true);XCTAssertEqual(installed["update"] as? Bool,true)
        XCTAssertNil(installed["resource"]); XCTAssertEqual(installed["page"] as? Int,3)
        XCTAssertEqual(AppWire.search(1,"",installed:false,tag:"Tool")["tags"] as? [String],["Tool"])
        let op=AppWire.installedOp(["id":11,"appDetailID":33,"favorite":false],"favorite")
        XCTAssertEqual(op["installId"] as? Int,11);XCTAssertEqual(op["detailId"] as? Int,33);XCTAssertEqual(op["favorite"] as? Bool,true)
    }
    func testWebsiteDomainsAndStreamAreDistinct() throws {
        let v=try WebWire.site(["alias":"native-test","webSiteGroupID":"4","listen":8080,"domainsText":"one.example\ntwo.example"],kind:"static")
        XCTAssertEqual(v["webSiteGroupID"] as? Int,4); XCTAssertEqual(v["webSiteGroupId"] as? Int,4)
        XCTAssertEqual((v["domains"] as? [SvcData])?.map{SvcValues.text($0["domain"])},["one.example","two.example"])
        XCTAssertNil(v["domainsText"]); XCTAssertNotNil(UUID(uuidString:SvcValues.text(v["taskID"])))
        XCTAssertEqual((v["appinstall"] as? SvcData)?["appDetailId"] as? Int,0)
        XCTAssertEqual(v["runtimeID"] as? Int,0);XCTAssertEqual(v["proxyProtocol"] as? String,"http://")
        let runtime:SvcData=["alias":"runtime","listen":80,"domainsText":"example.invalid","runtimeID":"23","port":9000]
        XCTAssertEqual((try WebWire.site(runtime,kind:"runtime"))["runtimeID"] as? Int,23)
        XCTAssertThrowsError(try WebWire.site(runtime.merging(["runtimeID":"0"]){_,n in n},kind:"runtime"))
        XCTAssertThrowsError(try WebWire.domain("https://one.example/path",80))
        XCTAssertThrowsError(try WebWire.domain("one.example",65536))
        let tunnel=try WebWire.site(["alias":"internal","targets":"db.internal:5432","streamPorts":"13306","udp":false],kind:"stream")
        XCTAssertEqual((tunnel["servers"] as? [SvcData])?.first?["server"] as? String,"db.internal:5432")
        XCTAssertEqual((tunnel["domains"] as? [SvcData])?.count,0)
    }
    func testManagementAddressDropsPanelSecretsAndPrefixes() throws {
        let base=try XCTUnwrap(URL(string:"https://example.invalid/panel?token=fixture#workspace"))
        XCTAssertNil(DBWire.managerURL(base,port:0));XCTAssertNil(DBWire.managerURL(base,port:65536))
        let a=try XCTUnwrap(DBWire.managerURL(base,port:8081))
        XCTAssertEqual(a.absoluteString,"http://example.invalid:8081")
        XCTAssertNil(a.query);XCTAssertNil(a.user);XCTAssertNil(a.password)
    }
    func testSiteOptionalServicesOnlyWhenValid() throws {
        let plain:SvcData=["alias":"site","listen":80,"webSiteGroupID":"2","domainsText":"example.invalid"]
        let withFTP=plain.merging(["enableFtp":true,"ftpUser":"user","ftpPassword":"密码"]){_,n in n}
        XCTAssertEqual((try WebWire.site(withFTP,kind:"static"))["ftpPassword"] as? String,Data("密码".utf8).base64EncodedString())
        XCTAssertThrowsError(try WebWire.site(plain.merging(["enableSSL":true]){_,n in n},kind:"static"))
        XCTAssertThrowsError(try WebWire.site(plain.merging(["createDb":true]){_,n in n},kind:"runtime"))
    }
    func testDBCredentialsUseUtf8AndNeverMutateInput(){
        let input:SvcData=["password":"中文 1","name":"db","superUser":false]
        let payload=DBWire.create(input,from:"remote",database:"pgsql")
        XCTAssertEqual(Data(base64Encoded:SvcValues.text(payload["password"])),Data("中文 1".utf8))
        XCTAssertEqual(payload["database"] as? String,"pgsql");XCTAssertEqual(input["password"] as? String,"中文 1")
    }
    func testRuntimePortsAndMountsPreserveIPv6AndEquals() throws{
        let ports=try RuntimeWire.ports("8000|80|::1\n443|443|")
        XCTAssertEqual(ports[0]["hostIP"] as? String,"::1");XCTAssertEqual(ports[1]["containerPort"] as? Int,443)
        XCTAssertThrowsError(try RuntimeWire.ports("65536|80|::"));XCTAssertThrowsError(try RuntimeWire.ports("0|80|"));XCTAssertThrowsError(try RuntimeWire.ports("80|1000|\n80|1001|"));XCTAssertEqual(ports[1]["hostIP"] as? String,"127.0.0.1")
        let e=try RuntimeWire.pairs("VAR=a=b",keys:["key","value"]);XCTAssertEqual(e.first?["value"] as? String,"a=b")
        let m=try RuntimeWire.pairs("/volume:1|/app",keys:["source","target"],sep:"|");XCTAssertEqual(m.first?["source"] as? String,"/volume:1");XCTAssertThrowsError(try RuntimeWire.pairs("missing",keys:["key","value"]))
    }
    func testProviderFieldsAreDocumentedSchemas(){XCTAssertEqual(SSLWire.providerFields["CloudFlare"],["email","apiKey"]);XCTAssertEqual(SSLWire.providerFields["AliESA"],["accessKey","secretKey"]);XCTAssertEqual(SSLWire.providerFields.count,26)}
}
