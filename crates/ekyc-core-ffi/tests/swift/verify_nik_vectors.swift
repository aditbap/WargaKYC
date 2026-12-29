import Foundation

struct NikVectors: Decodable {
    let testRegions: [String]
    let parseCases: [ParseCase]
    let crossCheckCases: [CrossCheckCase]

    enum CodingKeys: String, CodingKey {
        case testRegions = "test_regions"
        case parseCases = "parse_cases"
        case crossCheckCases = "cross_check_cases"
    }
}

struct ParseCase: Decodable {
    let name: String
    let nik: String
    let expected: ExpectedParse
}

struct ExpectedParse: Decodable {
    let status: String
    let province: String?
    let regency: String?
    let district: String?
    let day: UInt8?
    let month: UInt8?
    let yy: UInt8?
    let isFemale: Bool?
    let gender: String?
    let serial: String?
    let error: String?
    let code: String?

    enum CodingKeys: String, CodingKey {
        case status, province, regency, district, day, month, yy, gender, serial, error, code
        case isFemale = "is_female"
    }
}

struct CrossCheckCase: Decodable {
    let name: String
    let nik: String
    let printedDob: String?
    let printedGender: String?
    let printedProvinceCode: String?
    let printedRegencyCode: String?
    let expectedReasons: [String]

    enum CodingKeys: String, CodingKey {
        case name, nik
        case printedDob = "printed_dob"
        case printedGender = "printed_gender"
        case printedProvinceCode = "printed_province_code"
        case printedRegencyCode = "printed_regency_code"
        case expectedReasons = "expected_reasons"
    }
}

func fail(_ message: String) -> Never {
    fputs("FAIL: \(message)\n", stderr)
    exit(1)
}

func parseGender(_ raw: String?) -> FfiGender? {
    guard let raw = raw else { return nil }
    switch raw {
    case "male": return .male
    case "female": return .female
    default: fail("unknown gender '\(raw)'")
    }
}

func verifyParse(caseName: String, expected: ExpectedParse, context: String, run: () throws -> FfiNikInfo) {
    do {
        let info = try run()
        if expected.status != "ok" {
            fail("\(context) case '\(caseName)' expected err(\(expected.error ?? "?")), got ok")
        }
        guard info.province == expected.province,
              info.regency == expected.regency,
              info.district == expected.district,
              info.day == expected.day,
              info.month == expected.month,
              info.yy == expected.yy,
              info.isFemale == expected.isFemale,
              info.gender == parseGender(expected.gender),
              info.serial == expected.serial
        else {
            fail("\(context) case '\(caseName)' parsed field mismatch")
        }
    } catch let err as FfiNikError {
        if expected.status != "err" {
            fail("\(context) case '\(caseName)' expected ok, got error \(err)")
        }
        switch (expected.error, err) {
        case ("format", .Format):
            break
        case ("birth_date", .BirthDate):
            break
        case ("serial", .Serial):
            break
        case ("region", .Region(let actualCode)):
            if actualCode != expected.code {
                fail("\(context) case '\(caseName)' region code mismatch")
            }
        default:
            fail("\(context) case '\(caseName)' error mismatch: expected \(expected.error ?? "?"), got \(err)")
        }
    } catch {
        fail("\(context) case '\(caseName)' unexpected error: \(error)")
    }
}

@main
struct VerifyNikVectors {
    static func main() throws {
        guard CommandLine.arguments.count >= 2 else {
            fail("usage: verify_nik_swift <path-to-nik.json>")
        }

        let vectorsURL = URL(fileURLWithPath: CommandLine.arguments[1])
        let rawData = try Data(contentsOf: vectorsURL)
        let vectors = try JSONDecoder().decode(NikVectors.self, from: rawData)

        for tc in vectors.parseCases {
            verifyParse(caseName: tc.name, expected: tc.expected, context: "custom_regions") {
                try parseNikWithRegions(nik: tc.nik, regions: vectors.testRegions)
            }
            verifyParse(caseName: tc.name, expected: tc.expected, context: "embedded_wilayah") {
                try parseNik(nik: tc.nik)
            }
        }

        for tc in vectors.crossCheckCases {
            do {
                let info = try parseNikWithRegions(nik: tc.nik, regions: vectors.testRegions)
                let res = try crossCheckNik(
                    info: info,
                    printedDob: tc.printedDob,
                    printedGender: parseGender(tc.printedGender),
                    printedProvinceCode: tc.printedProvinceCode,
                    printedRegencyCode: tc.printedRegencyCode
                )
                let actualReasons = res.reasonCodes.map { reasonCodeAsStr(code: $0) }
                if actualReasons != tc.expectedReasons {
                    fail("cross_check case '\(tc.name)' reason_codes mismatch: \(actualReasons) != \(tc.expectedReasons)")
                }
                if res.isConsistent != tc.expectedReasons.isEmpty {
                    fail("cross_check case '\(tc.name)' is_consistent mismatch")
                }
            } catch {
                fail("cross_check case '\(tc.name)' failed: \(error)")
            }
        }

        if !regionExists(code: "31") || !regionExists(code: "317101") || regionName(code: "317101") != "Gambir" {
            fail("expected Jakarta / Gambir region lookup to succeed")
        }
        if !regionExists(code: "910101") || !regionExists(code: "930101") {
            fail("expected historical 910101 and current 930101 regions to exist")
        }
        if regionExists(code: "99") || regionName(code: "99") != nil {
            fail("expected unknown region 99 to be absent")
        }

        let w: UInt32 = 32
        let h: UInt32 = 32
        let flat = Data(repeating: 128, count: Int(w * h * 3))
        let flatQ = try computeQualityMetrics(pixels: flat, width: w, height: h, channels: 3)
        if abs(flatQ.blurLaplacianVar) >= 1e-6 || abs(flatQ.meanLuminance - 128.0) >= 1e-4 || abs(flatQ.glareRatio) >= 1e-6 {
            fail("flat quality metrics mismatch")
        }

        var checker = Data(capacity: Int(w * h * 4))
        for y in 0..<h {
            for x in 0..<w {
                let v: UInt8 = (x + y) % 2 == 0 ? 200 : 40
                checker.append(contentsOf: [v, v, v, 255])
            }
        }
        let sharpQ = try computeQualityMetrics(pixels: checker, width: w, height: h, channels: 4)
        if sharpQ.blurLaplacianVar <= 1000.0 {
            fail("checkerboard quality metrics expected > 1000")
        }

        var glare = Data(repeating: 100, count: 10 * 10 * 3)
        for i in 0..<20 {
            glare[i * 3] = 255
            glare[i * 3 + 1] = 255
            glare[i * 3 + 2] = 255
        }
        let glareQ = try computeQualityMetrics(pixels: glare, width: 10, height: 10, channels: 3)
        if abs(glareQ.glareRatio - 0.2) >= 1e-5 {
            fail("glare ratio mismatch: \(glareQ.glareRatio)")
        }

        print("Swift parity OK: \(vectors.parseCases.count) parse cases (x2), \(vectors.crossCheckCases.count) cross-check cases, region lookup, quality metrics.")
    }
}
