import Foundation

/// Odpowiedzi przewoźników do testów śledzenia po numerze.
///
/// Fikstury „nie znaleziono” (InPost, DPD, Poczta Polska, ORLEN) to dosłowne odpowiedzi prawdziwych endpointów
/// na fikcyjne numery. Fikstury z historią mają kształt prawdziwych odpowiedzi (te same znaczniki, prefiksy
/// i nazwy pól), ale dane są zmyślone.
enum TrackerFixtures {
    // MARK: InPost (ShipX)

    static let inpostReadyToPickup = #"""
    {
      "tracking_number": "520000017153010012345678",
      "service": "inpost_locker_standard",
      "type": "inpost_locker_standard",
      "status": "ready_to_pickup",
      "custom_attributes": {
        "size": "A",
        "target_machine_id": "KRA010",
        "target_machine_detail": {
          "name": "KRA010",
          "opening_hours": "24/7",
          "location_description": "Przy sklepie spożywczym",
          "location": {"latitude": 50.03501, "longitude": 19.95921},
          "address": {"line1": "Wielicka 28", "line2": "30-552 Kraków"},
          "type": ["parcel_locker"],
          "location247": true
        },
        "end_of_week_collection": false
      },
      "tracking_details": [
        {"status": "ready_to_pickup", "origin_status": "RTP", "agency": null, "location": null, "datetime": "2026-11-20T07:12:44.000+01:00"},
        {"status": "out_for_delivery", "origin_status": "OFD", "agency": null, "location": null, "datetime": "2026-11-20T05:48:02.000+01:00"},
        {"status": "adopted_at_source_branch", "origin_status": "ASB", "agency": "KRA", "location": null, "datetime": "2026-11-19T21:30:15.000+01:00"},
        {"status": "collected_from_sender", "origin_status": "CFS", "agency": null, "location": null, "datetime": "2026-11-19T13:05:40.000+01:00"},
        {"status": "confirmed", "origin_status": "CNF", "agency": null, "location": null, "datetime": "2026-11-18T10:02:11.000+01:00"}
      ],
      "expected_flow": [],
      "created_at": "2026-11-18T10:02:11.120+01:00",
      "updated_at": "2026-11-20T07:12:44.531+01:00"
    }
    """#

    /// Tylko etykieta — paczka jeszcze nie nadana, kurier do drzwi, nowy (nieznany słownikowi) status w historii.
    static let inpostCourierCreated = #"""
    {
      "tracking_number": "620000017153010012345678",
      "service": "inpost_courier_standard",
      "type": "inpost_courier_standard",
      "status": "confirmed",
      "custom_attributes": {},
      "tracking_details": [
        {"status": "some_brand_new_status", "origin_status": "XYZ", "agency": null, "datetime": "2026-11-18T10:05:00.000+01:00"},
        {"status": "confirmed", "origin_status": "CNF", "agency": null, "datetime": "2026-11-18T10:02:11.000+01:00"}
      ],
      "expected_flow": [],
      "created_at": "2026-11-18T10:02:11.120+01:00",
      "updated_at": "2026-11-18T10:05:00.531+01:00"
    }
    """#

    /// Dosłowna odpowiedź 404 dla numeru 000000000000000000000000.
    static let inpostNotFound =
        #"{"trackingNumber":"000000000000000000000000","message":"Tracking information about 000000000000000000000000 shipment has not been found."}"#

    // MARK: DPD (HTML)

    /// Fragment zwracany przez `findPackage`: ten sam kontener co na stronie błędu, w środku `table.table-track`.
    /// Wiersze od najnowszego; opisy z encjami, znacznikami w komórkach i pustą komórką oddziału.
    static let dpdHistory = #"""
    <div xmlns:xs="http://www.w3.org/2001/XMLSchema" class="single-package">
       <!-- historia przesyłki -->
       <script type="text/javascript">var rows = "<tr><td>2000-01-01</td><td>00:00:00</td><td>fałszywy wiersz</td></tr>";</script>
       <fieldset class="compact">
          <legend>Przesy&#322;ka 0000123456789U</legend>
          <table class="table table-track" cellspacing="0">
             <thead>
                <tr>
                   <th>Data</th>
                   <th>Godzina</th>
                   <th>Opis</th>
                   <th>Oddzia&#322;</th>
                </tr>
             </thead>
             <tbody>
                <tr class="even">
                   <td>2026-11-20</td>
                   <td>11:43:10</td>
                   <td>Powiadomienie SMS</td>
                   <td>&nbsp;</td>
                </tr>
                <tr class="odd">
                   <td>2026-11-20</td>
                   <td>11:42:07</td>
                   <td>Przesy&#322;ka dor&#281;czona<br>odebra&#x142;: <b>KOWALSKI &amp; SYN</b>
                   </td>
                   <td>Krak&oacute;w</td>
                </tr>
                <tr class="even">
                   <td>2026-11-20</td>
                   <td>06:15:33</td>
                   <td>Wydanie przesyłki do doręczenia</td>
                   <td>Kraków</td>
                </tr>
                <tr class="odd">
                   <td>2026-11-19</td>
                   <td>22:10:02</td>
                   <td>Przyjęcie przesyłki w oddziale DPD</td>
                   <td>Kraków</td>
                </tr>
                <tr class="even">
                   <td>2026-11-19</td>
                   <td>14:20:45</td>
                   <td>Przesyłka odebrana przez Kuriera</td>
                   <td>Warszawa</td>
                </tr>
                <tr class="odd">
                   <td>2026-11-18</td>
                   <td>09:01:12</td>
                   <td>Zarejestrowano dane przesyłki, przesyłka jeszcze nie nadana</td>
                   <td>Warszawa</td>
                </tr>
             </tbody>
          </table>
       </fieldset>
    </div>
    """#

    /// Dosłowna odpowiedź (HTTP 200) dla numeru 0000000000000A.
    static let dpdNotFound = #"""
    <div xmlns:xs="http://www.w3.org/2001/XMLSchema" class="single-package">
       <fieldset class="compact">
          <p>Wprowadzono błędny numer przesyłki (0000000000000A)</p>
          <p>Powodem tego może być</p>
          <ul>
             <li>
                <p>wprowadzenie niepoprawnego numeru</p>
             </li>
             <li>
                <p>numer listu przewozowego nie został jeszcze wprowadzony do naszego systemu informatycznego, bardzo prosimy o ponowne wpisanie
                   numeru przesyłki następnego dnia po nadaniu w godzinach porannych
                </p>
             </li>
          </ul>
       </fieldset>
    </div>
    """#

    // MARK: Poczta Polska (SOAP)

    /// Prawdziwa odpowiedź jest jedną linią bez białych znaków między znacznikami — tak ją tu sklejamy.
    private static func compact(_ xml: String) -> String {
        xml.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined()
    }

    private static let pocztaHead = """
    <?xml version='1.0' encoding='utf-8'?>
    <soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/">
    <soapenv:Body>
    <ns:sprawdzPrzesylkeResponse xmlns:ns="http://sledzenie.pocztapolska.pl">
    <ns:return xmlns:ns1="http://ws.sledzenie.pocztapolska.pl/xsd" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:type="ns1:Przesylka">
    """

    private static let pocztaTail = """
    </ns:return>
    </ns:sprawdzPrzesylkeResponse>
    </soapenv:Body>
    </soapenv:Envelope>
    """

    /// Historia chronologicznie (najstarsze pierwsze), prefiksy i `xsi:nil` jak w prawdziwej odpowiedzi.
    static let pocztaHistory = compact(pocztaHead + "\n" + """
    <ax21:danePrzesylki xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd" xsi:type="ax21:DanePrzesylki">
    <ax21:dataNadania>2026-11-17</ax21:dataNadania>
    <ax21:format xsi:nil="true"/>
    <ax21:kodKrajuNadania>PL</ax21:kodKrajuNadania>
    <ax21:kodKrajuPrzezn>PL</ax21:kodKrajuPrzezn>
    <ax21:kodRodzPrzes>PX</ax21:kodRodzPrzes>
    <ax21:krajNadania>Polska</ax21:krajNadania>
    <ax21:krajPrzezn>Polska</ax21:krajPrzezn>
    <ax21:masa>1.25</ax21:masa>
    <ax21:numer>PX1234567890</ax21:numer>
    <ax21:procedura xsi:nil="true"/>
    <ax21:rodzPrzes>Pocztex Kurier 48</ax21:rodzPrzes>
    <ax21:urzadNadania xsi:type="ax21:Jednostka">
    <ax21:daneSzczegolowe xsi:nil="true"/>
    <ax21:nazwa>UP Warszawa 1</ax21:nazwa>
    </ax21:urzadNadania>
    <ax21:urzadPrzezn xsi:type="ax21:Jednostka">
    <ax21:daneSzczegolowe xsi:nil="true"/>
    <ax21:nazwa>UP Krak&#243;w 23</ax21:nazwa>
    </ax21:urzadPrzezn>
    <ax21:zakonczonoObsluge>true</ax21:zakonczonoObsluge>
    <ax21:zdarzenia xsi:type="ax21:ListaZdarzen">
    <ax21:zdarzenie xsi:type="ax21:Zdarzenie">
    <ax21:czas>2026-11-17 15:02</ax21:czas>
    <ax21:jednostka xsi:type="ax21:Jednostka">
    <ax21:daneSzczegolowe xsi:nil="true"/>
    <ax21:nazwa>UP Warszawa 1</ax21:nazwa>
    </ax21:jednostka>
    <ax21:kod>P_NAD</ax21:kod>
    <ax21:konczace>false</ax21:konczace>
    <ax21:nazwa>Nadanie</ax21:nazwa>
    <ax21:przyczyna xsi:nil="true"/>
    </ax21:zdarzenie>
    <ax21:zdarzenie xsi:type="ax21:Zdarzenie">
    <ax21:czas>2026-11-18 03:41</ax21:czas>
    <ax21:jednostka xsi:type="ax21:Jednostka">
    <ax21:daneSzczegolowe xsi:nil="true"/>
    <ax21:nazwa>WER Warszawa</ax21:nazwa>
    </ax21:jednostka>
    <ax21:kod>P_WZL</ax21:kod>
    <ax21:konczace>false</ax21:konczace>
    <ax21:nazwa>Wysłanie z węzła</ax21:nazwa>
    <ax21:przyczyna xsi:nil="true"/>
    </ax21:zdarzenie>
    <ax21:zdarzenie xsi:type="ax21:Zdarzenie">
    <ax21:czas>2026-11-19 10:26</ax21:czas>
    <ax21:jednostka xsi:type="ax21:Jednostka">
    <ax21:daneSzczegolowe xsi:nil="true"/>
    <ax21:nazwa>UP Krak&#243;w 23</ax21:nazwa>
    </ax21:jednostka>
    <ax21:kod>P_A</ax21:kod>
    <ax21:konczace>false</ax21:konczace>
    <ax21:nazwa>Awizo</ax21:nazwa>
    <ax21:przyczyna xsi:type="ax21:Przyczyna">
    <ax21:kod>ADRNIEOB</ax21:kod>
    <ax21:nazwa>Adresat nieobecny</ax21:nazwa>
    </ax21:przyczyna>
    </ax21:zdarzenie>
    <ax21:zdarzenie xsi:type="ax21:Zdarzenie">
    <ax21:czas>2026-11-20 16:48</ax21:czas>
    <ax21:jednostka xsi:type="ax21:Jednostka">
    <ax21:daneSzczegolowe xsi:nil="true"/>
    <ax21:nazwa>UP Krak&#243;w 23</ax21:nazwa>
    </ax21:jednostka>
    <ax21:kod>P_OWU</ax21:kod>
    <ax21:konczace>true</ax21:konczace>
    <ax21:nazwa>Odebrano w urzędzie</ax21:nazwa>
    <ax21:przyczyna xsi:nil="true"/>
    </ax21:zdarzenie>
    </ax21:zdarzenia>
    </ax21:danePrzesylki>
    <ax21:numer xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd">PX1234567890</ax21:numer>
    <ax21:status xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd">0</ax21:status>
    """ + "\n" + pocztaTail)

    /// Przesyłka zagraniczna zarejestrowana w systemie, ale jeszcze bez zdarzeń (status 2).
    static let pocztaNoEvents = compact(pocztaHead + "\n" + """
    <ax21:danePrzesylki xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd" xsi:type="ax21:DanePrzesylki">
    <ax21:dataNadania xsi:nil="true"/>
    <ax21:krajNadania>Chiny</ax21:krajNadania>
    <ax21:krajPrzezn>Polska</ax21:krajPrzezn>
    <ax21:numer>RR123456789PL</ax21:numer>
    <ax21:rodzPrzes>Przesyłka polecona</ax21:rodzPrzes>
    <ax21:urzadNadania xsi:nil="true"/>
    <ax21:urzadPrzezn xsi:nil="true"/>
    <ax21:zakonczonoObsluge>false</ax21:zakonczonoObsluge>
    <ax21:zdarzenia xsi:type="ax21:ListaZdarzen"/>
    </ax21:danePrzesylki>
    <ax21:numer xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd">RR123456789PL</ax21:numer>
    <ax21:status xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd">2</ax21:status>
    """ + "\n" + pocztaTail)

    /// Przesyłka z zagranicy: bez urzędu nadania, zdarzenie bez godziny, kod spoza tabeli statusów.
    static let pocztaInternational = compact(pocztaHead + "\n" + """
    <ax21:danePrzesylki xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd" xsi:type="ax21:DanePrzesylki">
    <ax21:dataNadania>2026-11-10</ax21:dataNadania>
    <ax21:krajNadania>Chiny</ax21:krajNadania>
    <ax21:krajPrzezn>Polska</ax21:krajPrzezn>
    <ax21:numer>RR123456789PL</ax21:numer>
    <ax21:rodzPrzes>Przesyłka polecona</ax21:rodzPrzes>
    <ax21:urzadNadania xsi:nil="true"/>
    <ax21:urzadPrzezn xsi:type="ax21:Jednostka">
    <ax21:nazwa>UP Gdańsk 50</ax21:nazwa>
    </ax21:urzadPrzezn>
    <ax21:zdarzenia xsi:type="ax21:ListaZdarzen">
    <ax21:zdarzenie xsi:type="ax21:Zdarzenie">
    <ax21:czas xsi:nil="true"/>
    <ax21:jednostka xsi:nil="true"/>
    <ax21:kod>P_ZWOLDDOR</ax21:kod>
    <ax21:konczace>false</ax21:konczace>
    <ax21:nazwa>Przesyłka w transporcie z kraju nadania</ax21:nazwa>
    <ax21:przyczyna xsi:nil="true"/>
    </ax21:zdarzenie>
    </ax21:zdarzenia>
    </ax21:danePrzesylki>
    <ax21:numer xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd">RR123456789PL</ax21:numer>
    <ax21:status xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd">1</ax21:status>
    """ + "\n" + pocztaTail)

    /// Dosłowna odpowiedź dla numeru 00000000000000000000.
    static let pocztaNotFound = #"<?xml version='1.0' encoding='utf-8'?><soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/"><soapenv:Body><ns:sprawdzPrzesylkeResponse xmlns:ns="http://sledzenie.pocztapolska.pl"><ns:return xmlns:ns1="http://ws.sledzenie.pocztapolska.pl/xsd" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:type="ns1:Przesylka"><ax21:danePrzesylki xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd" xsi:nil="true"/><ax21:numer xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd">00000000000000000000</ax21:numer><ax21:status xmlns:ax21="http://ws.sledzenie.pocztapolska.pl/xsd">-1</ax21:status></ns:return></ns:sprawdzPrzesylkeResponse></soapenv:Body></soapenv:Envelope>"#

    static let pocztaFault = #"<?xml version='1.0' encoding='utf-8'?><soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/"><soapenv:Body><soapenv:Fault><faultcode>soapenv:Server</faultcode><faultstring>WSDoAllReceiver: security processing failed</faultstring><detail/></soapenv:Fault></soapenv:Body></soapenv:Envelope>"#

    // MARK: ORLEN Paczka (JSONP)

    static let orlenHistory = #"""
    callback({"status":"OK","number":"0001234567890","full":true,"historyHtml":"<ul><li>…</li></ul>","history":[{"date":"20-11-2026, 09:14","code":"300","label":"Twoja paczka czeka na Ciebie w punkcie odbioru. Odbierz ją w ciągu 3 dni, potem nastąpi zwrot do nadawcy. ","labelShort":"Paczka gotowa do odbioru"},{"date":"19-11-2026, 22:31","code":"220","label":"Paczka w sortowni regionalnej","labelShort":"Paczka w sortowni regionalnej"},{"date":"19-11-2026, 08:02","code":"200","label":"Z przyjemnością informujemy, że Twoja paczka została nadana. ","labelShort":"Paczka nadana"},{"date":"18-11-2026, 17:45","code":"100","label":"Twoja paczka jest w trakcie przygotowania przez nadawcę ","labelShort":"Paczka w trakcie przygotowania"}],"label":"Paczka gotowa do odbioru","return":false,"truckNo":"","returnTruck":""});
    """#

    /// Dosłowna odpowiedź dla identyfikatora 0000000000000.
    static let orlenNotFound = #"callback({"err":1003});"#

    // MARK: FedEx krajowy

    static let fedexPolandHistory = #"""
    {
      "level": 0,
      "status": "OK",
      "tuid": null,
      "type": null,
      "trackingKey": "123456789012",
      "deliveryDate": "2026-11-20",
      "deliveryDepot": "Kraków",
      "shipmentDate": "2026-11-18",
      "shipmentDepot": "Warszawa",
      "weight": 2.5,
      "parcelQty": 1,
      "shipmentNo": "6212345678",
      "processStep": 4.0,
      "processType": "D",
      "processStepStyle": "done",
      "events": [
        {"depot": "Warszawa", "euid": null, "eventDate": "2026-11-18T19:22:05+0100", "eventName": "Przesyłka w oddziale FedEx.", "eventExId": 1, "bitMark": null, "eventCode": "ODD", "act": 1, "argsExtra": null, "signature": null},
        {"depot": "Kraków", "euid": null, "eventDate": "2026-11-20T07:40:14+0100", "eventName": "Przesyłka wydana do doręczenia kurierowi FedEx.", "eventExId": 2, "bitMark": null, "eventCode": "WYD", "act": 1, "argsExtra": null, "signature": null},
        {"depot": "Kraków", "euid": null, "eventDate": "2026-11-20T11:05:31+0100", "eventName": "Przesyłka doręczona do odbiorcy.", "eventExId": 3, "bitMark": null, "eventCode": "DOR", "act": 1, "argsExtra": null, "signature": "KOWALSKI"}
      ],
      "shipmentExtId": null
    }
    """#

    // MARK: DHL (Unified API)

    static let dhlShipment = #"""
    {
      "shipments": [
        {
          "id": "12345678901",
          "service": "parcel-pl",
          "origin": {"address": {"countryCode": "PL", "postalCode": "02-823", "addressLocality": "Warszawa"}},
          "destination": {"address": {"countryCode": "PL", "postalCode": "30-552", "addressLocality": "Kraków"}},
          "status": {
            "timestamp": "2026-11-20T08:15:00",
            "location": {"address": {"countryCode": "PL", "addressLocality": "Kraków"}},
            "statusCode": "transit",
            "status": "transit",
            "description": "przesyłka przekazana kurierowi do doręczenia"
          },
          "estimatedTimeOfDelivery": "2026-11-20T00:00:00",
          "estimatedDeliveryTimeFrame": {"estimatedFrom": "2026-11-20T10:00:00", "estimatedThrough": "2026-11-20T14:00:00"},
          "details": {"proofOfDeliverySignedAvailable": false, "totalNumberOfPieces": 1},
          "events": [
            {
              "timestamp": "2026-11-20T08:15:00",
              "location": {"address": {"countryCode": "PL", "addressLocality": "Kraków"}},
              "statusCode": "transit",
              "status": "transit",
              "description": "przesyłka przekazana kurierowi do doręczenia"
            },
            {
              "timestamp": "2026-11-19T23:40:00",
              "location": {"address": {"countryCode": "PL", "addressLocality": "Warszawa"}},
              "statusCode": "transit",
              "status": "transit",
              "description": "przesyłka przyjęta w terminalu nadawczym DHL"
            },
            {
              "timestamp": "2026-11-19T12:05:00",
              "statusCode": "pre-transit",
              "status": "pre-transit",
              "description": "DHL otrzymał dane elektroniczne przesyłki."
            }
          ]
        }
      ],
      "possibleAdditionalShipmentsUrl": ["/track/shipments?trackingNumber=12345678901&service=express"]
    }
    """#

    static let dhlNotFound = #"{"title":"No result found","detail":"No shipment with given tracking number found.","status":404}"#

    // MARK: UPS (Tracking API)

    static let upsToken =
        #"{"token_type":"Bearer","issued_at":"1795000000000","client_id":"ups-client","access_token":"ups-access-token","expires_in":"14399","status":"approved"}"#

    static let upsOutForDelivery = #"""
    {
      "trackResponse": {
        "shipment": [
          {
            "inquiryNumber": "1Z999AA10123456784",
            "package": [
              {
                "trackingNumber": "1Z999AA10123456784",
                "deliveryDate": [{"type": "SDD", "date": "20261121"}],
                "deliveryTime": {"type": "EDW", "startTime": "100000", "endTime": "140000"},
                "activity": [
                  {
                    "location": {"address": {"city": "Kraków", "stateProvince": "", "countryCode": "PL", "country": "PL"}, "slic": "5731"},
                    "status": {"type": "O", "description": "Wydano do doręczenia", "code": "OT", "statusCode": "021"},
                    "date": "20261121",
                    "time": "061500"
                  },
                  {
                    "location": {"address": {"city": "Kraków", "stateProvince": "", "countryCode": "PL", "country": "PL"}, "slic": "5731"},
                    "status": {"type": "I", "description": "Przybycie do placówki", "code": "AR", "statusCode": "005"},
                    "date": "20261120",
                    "time": "223000"
                  },
                  {
                    "location": {"address": {"city": "Koeln", "stateProvince": "", "countryCode": "DE", "country": "DE"}, "slic": "4950"},
                    "status": {"type": "I", "description": "Wyjazd z placówki", "code": "DP", "statusCode": "005"},
                    "date": "20261120",
                    "time": "031000"
                  },
                  {
                    "location": {"address": {"city": "Koeln", "stateProvince": "", "countryCode": "DE", "country": "DE"}, "slic": "4950"},
                    "status": {"type": "P", "description": "Odebrano od nadawcy", "code": "OR", "statusCode": "038"},
                    "date": "20261119",
                    "time": "174500"
                  },
                  {
                    "location": {"address": {"countryCode": "DE", "country": "DE"}},
                    "status": {"type": "M", "description": "Nadawca utworzył etykietę, firma UPS jeszcze nie otrzymała przesyłki.", "code": "MP", "statusCode": "003"},
                    "date": "20261119",
                    "time": "101200"
                  }
                ],
                "currentStatus": {"description": "Wydano do doręczenia", "code": "021", "simplifiedTextDescription": "Wydano do doręczenia"},
                "packageAddress": [
                  {"type": "ORIGIN", "name": "", "attentionName": "", "address": {"city": "KOELN", "stateProvince": "", "countryCode": "DE", "country": "DE"}},
                  {"type": "DESTINATION", "name": "", "attentionName": "", "address": {"city": "KRAKOW", "stateProvince": "", "countryCode": "PL", "country": "PL"}}
                ],
                "weight": {"unitOfMeasurement": "KGS", "weight": "2.50"},
                "service": {"code": "011", "levelCode": "011", "description": "UPS Standard"},
                "packageCount": 1
              }
            ]
          }
        ]
      }
    }
    """#

    static let upsDelivered = #"""
    {
      "trackResponse": {
        "shipment": [
          {
            "inquiryNumber": "1Z999AA10123456784",
            "package": [
              {
                "trackingNumber": "1Z999AA10123456784",
                "deliveryDate": [{"type": "DEL", "date": "20261121"}],
                "deliveryTime": {"type": "DEL", "endTime": "114207"},
                "activity": [
                  {
                    "location": {"address": {"city": "Kraków", "countryCode": "PL", "country": "PL"}},
                    "status": {"type": "D", "description": "DORĘCZONO", "code": "KB", "statusCode": "011"},
                    "date": "20261121",
                    "time": "114207"
                  },
                  {
                    "location": {"address": {"city": "Kraków", "countryCode": "PL", "country": "PL"}},
                    "status": {"type": "X", "description": "Odbiorca był nieobecny. Podejmiemy kolejną próbę.", "code": "48", "statusCode": "012"},
                    "date": "20261120",
                    "time": "151000"
                  }
                ],
                "currentStatus": {"description": "Doręczono", "code": "011"},
                "packageAddress": [],
                "packageCount": 1
              }
            ]
          }
        ]
      }
    }
    """#

    static let upsNotFound = #"{"response":{"errors":[{"code":"TW0001","message":"Tracking Information Not Found"}]}}"#

    static let upsInvalidCredentials = #"{"response":{"errors":[{"code":"10401","message":"ClientId is Invalid"}]}}"#

    // MARK: FedEx (Track API)

    static let fedexToken = #"{"access_token":"fedex-access-token","token_type":"bearer","expires_in":3599,"scope":"CXS"}"#

    static let fedexInTransit = #"""
    {
      "transactionId": "0e671149-016f-4e7b-9a5a-9ef8a1e7f0c2",
      "output": {
        "completeTrackResults": [
          {
            "trackingNumber": "123456789012",
            "trackResults": [
              {
                "trackingNumberInfo": {"trackingNumber": "123456789012", "trackingNumberUniqueId": "", "carrierCode": "FDXE"},
                "shipperInformation": {"contact": {}, "address": {"city": "MEMPHIS", "stateOrProvinceCode": "TN", "countryCode": "US", "residential": false, "countryName": "United States"}},
                "recipientInformation": {"contact": {}, "address": {"city": "WARSZAWA", "countryCode": "PL", "residential": false, "countryName": "Poland"}},
                "latestStatusDetail": {
                  "code": "AR",
                  "derivedCode": "IT",
                  "statusByLocale": "W drodze",
                  "description": "Arrived at FedEx location",
                  "scanLocation": {"city": "ROISSY CHARLES DE GAULLE CEDEX", "countryCode": "FR", "residential": false, "countryName": "France"}
                },
                "dateAndTimes": [
                  {"type": "ACTUAL_PICKUP", "dateTime": "2026-11-17T16:20:00-06:00"},
                  {"type": "SHIP", "dateTime": "2026-11-17T00:00:00-06:00"},
                  {"type": "ESTIMATED_DELIVERY", "dateTime": "2026-11-21T18:00:00+01:00"}
                ],
                "estimatedDeliveryTimeWindow": {"window": {"begins": "2026-11-21T09:00:00+01:00", "ends": "2026-11-21T18:00:00+01:00"}},
                "scanEvents": [
                  {
                    "date": "2026-11-19T07:35:00+01:00",
                    "eventType": "AR",
                    "eventDescription": "Dotarła do placówki FedEx",
                    "exceptionCode": "",
                    "exceptionDescription": "",
                    "scanLocation": {"streetLines": [""], "city": "ROISSY CHARLES DE GAULLE CEDEX", "countryCode": "FR", "residential": false, "countryName": "France"},
                    "locationType": "SORT_FACILITY",
                    "derivedStatusCode": "IT",
                    "derivedStatus": "W drodze"
                  },
                  {
                    "date": "2026-11-18T03:12:00-06:00",
                    "eventType": "DP",
                    "eventDescription": "Opuściła placówkę FedEx",
                    "exceptionCode": "",
                    "exceptionDescription": "",
                    "scanLocation": {"streetLines": [""], "city": "MEMPHIS", "stateOrProvinceCode": "TN", "countryCode": "US", "residential": false, "countryName": "United States"},
                    "locationType": "FEDEX_FACILITY",
                    "derivedStatusCode": "IT",
                    "derivedStatus": "W drodze"
                  },
                  {
                    "date": "2026-11-17T16:20:00-06:00",
                    "eventType": "PU",
                    "eventDescription": "Odebrano",
                    "exceptionCode": "",
                    "exceptionDescription": "",
                    "scanLocation": {"streetLines": [""], "city": "MEMPHIS", "stateOrProvinceCode": "TN", "countryCode": "US", "residential": false, "countryName": "United States"},
                    "locationType": "PICKUP_LOCATION",
                    "derivedStatusCode": "PU",
                    "derivedStatus": "Odebrano"
                  },
                  {
                    "date": "2026-11-17T09:01:00-06:00",
                    "eventType": "OC",
                    "eventDescription": "Informacje o przesyłce wysłane do FedEx",
                    "exceptionCode": "",
                    "exceptionDescription": "",
                    "scanLocation": {"streetLines": [""], "residential": false},
                    "locationType": "CUSTOMER",
                    "derivedStatusCode": "IN",
                    "derivedStatus": "Etykieta utworzona"
                  }
                ],
                "availableImages": [],
                "packageDetails": {"count": "1"}
              }
            ]
          }
        ]
      }
    }
    """#

    static let fedexDeliveryException = #"""
    {
      "transactionId": "5a1c3f10-0d2e-4b62-8f6c-3c6c4f3f9a11",
      "output": {
        "completeTrackResults": [
          {
            "trackingNumber": "123456789012",
            "trackResults": [
              {
                "trackingNumberInfo": {"trackingNumber": "123456789012", "carrierCode": "FDXE"},
                "latestStatusDetail": {"code": "DE", "derivedCode": "DE", "statusByLocale": "Wyjątek w doręczeniu", "description": "Delivery exception"},
                "dateAndTimes": [{"type": "SHIP", "dateTime": "2026-11-17T00:00:00+01:00"}],
                "scanEvents": [
                  {
                    "date": "2026-11-20T12:10:00+01:00",
                    "eventType": "DE",
                    "eventDescription": "Wyjątek w doręczeniu",
                    "exceptionCode": "08",
                    "exceptionDescription": "Odbiorca nieobecny lub firma zamknięta",
                    "scanLocation": {"city": "WARSZAWA", "countryCode": "PL"},
                    "derivedStatusCode": "DE",
                    "derivedStatus": "Wyjątek w doręczeniu"
                  }
                ]
              }
            ]
          }
        ]
      }
    }
    """#

    static let fedexNotFound = #"""
    {
      "transactionId": "a6b1d2f0-8a4e-4d53-9d0a-1f7f3b1a2c3d",
      "output": {
        "completeTrackResults": [
          {
            "trackingNumber": "000000000000",
            "trackResults": [
              {
                "trackingNumberInfo": {"trackingNumber": "000000000000", "trackingNumberUniqueId": "", "carrierCode": ""},
                "error": {"code": "TRACKING.TRACKINGNUMBER.NOTFOUND", "message": "Tracking number cannot be found. Please correct the tracking number and try again."}
              }
            ]
          }
        ]
      }
    }
    """#

    static let fedexInvalidCredentials =
        #"{"transactionId":"f2b7b1b3-33f1-4b5e-a6a3-4dd9a7a3c001","errors":[{"code":"NOT.AUTHORIZED.ERROR","message":"The given client credentials were not valid. Please modify your request and try again."}]}"#
}
