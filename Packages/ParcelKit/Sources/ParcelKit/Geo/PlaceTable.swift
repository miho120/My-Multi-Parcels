import Foundation

// Plik wygenerowany z danych GeoNames (https://www.geonames.org, licencja CC BY 4.0):
// polskie miejscowości powyżej 4 tys. mieszkańców oraz węzły logistyczne przewoźników.
// Format wiersza: nazwa|szerokość|długość.
enum PlaceTable {
    static let raw: String = """
Warszawa|52.230|21.012
Kraków|50.061|19.937
Wrocław|51.103|17.030
Łódź|51.771|19.474
Poznań|52.407|16.930
Gdańsk|54.352|18.649
Szczecin|53.429|14.553
Lublin|51.251|22.570
Bydgoszcz|53.123|18.008
Białystok|53.133|23.164
Katowice|50.260|19.022
Gdynia|54.519|18.532
Częstochowa|50.796|19.124
Sosnowiec|50.287|19.104
Radom|51.403|21.147
Mokotów|52.193|21.035
Gliwice|50.298|18.677
Rzeszów|50.041|21.999
Toruń|53.014|18.598
Kielce|50.870|20.628
Zabrze|50.325|18.786
Bytom|50.348|18.933
Praga Południe|52.244|21.085
Bielsko-Biala|49.822|19.047
Olsztyn|53.784|20.493
Ursynów|52.151|21.050
Ruda Śląska|50.258|18.856
Rybnik|50.097|18.542
Wola|52.235|20.960
Bielany|52.292|20.935
Tychy|50.137|18.966
Białołeka|52.321|20.972
Opole|50.671|17.926
Elbląg|54.152|19.409
Płock|52.547|19.706
Wałbrzych|50.771|16.284
Targówek|52.292|21.048
Bemowo|52.255|20.908
Włocławek|52.648|19.068
Zielona Góra|51.935|15.506
Tarnów|50.014|20.987
Dąbrowa Górnicza|50.334|19.205
Gorzów Wielkopolski|52.734|15.225
Chorzów|50.306|18.974
Kalisz|51.761|18.091
Koszalin|54.194|16.172
Legnica|51.210|16.162
Śródmieście|52.229|21.016
Słupsk|54.464|17.029
Jaworzno|50.205|19.275
Jastrzębie Zdrój|49.955|18.575
Praga Północ|52.254|21.035
Grudziądz|53.484|18.754
Nowy Sącz|49.622|20.697
Ochota|52.221|20.985
Konin|52.223|18.251
Piotrków Trybunalski|51.405|19.703
Inowrocław|52.799|18.264
Lubin|51.401|16.201
Jelenia Góra|50.900|15.729
Wawer|52.197|21.178
Siedlce|52.168|22.290
Piła|53.151|16.738
Ostrowiec Świętokrzyski|50.929|21.385
Siemianowice Śląskie|50.327|19.029
Ostrów Wielkopolski|51.655|17.807
Mysłowice|50.207|19.167
Stargard|53.337|15.050
Pabianice|51.664|19.355
Gniezno|52.535|17.583
Fordon|53.148|18.170
Suwałki|54.112|22.931
Tomaszów Mazowiecki|51.531|20.009
Przemyśl|49.785|22.767
Stalowa Wola|50.583|22.053
Zamość|50.723|23.252
Kędzierzyn-Koźle|50.350|18.226
Głogów|51.664|16.084
Leszno|51.840|16.575
Żory|50.045|18.701
Bełchatów|51.369|19.357
Łomża|53.178|22.059
Tarnowskie Góry|50.445|18.861
Świdnica|50.844|16.489
Chełm|51.143|23.472
Tczew|54.092|18.778
Piekary Śląskie|50.380|18.927
Mielec|50.287|21.424
Racibórz|50.092|18.219
Będzin|50.326|19.126
Zgierz|51.856|19.406
Biała Podlaska|52.032|23.117
Ełk|53.828|22.365
Świętochłowice|50.296|18.917
Pruszków|52.171|20.812
Ostrołęka|53.086|21.576
Starachowice|51.037|21.071
Zawiercie|50.488|19.417
Żoliborz|52.269|20.986
Legionowo|52.401|20.927
Tarnobrzeg|50.573|21.679
Puławy|51.417|21.969
Wodzisław Śląski|50.004|18.472
Skarżysko-Kamienna|51.113|20.872
Skierniewice|51.955|20.158
Kutno|52.231|19.364
Krosno|49.689|21.771
Dębica|50.051|21.411
Ursus|52.195|20.884
Nysa|50.474|17.334
Starogard Gdański|53.964|18.526
Wejherowo|54.606|18.236
Ciechanów|52.881|20.620
Rumia|54.571|18.388
Radomsko|51.067|19.445
Zduńska Wola|51.599|18.940
Sieradz|51.596|18.730
Kołobrzeg|54.176|15.583
Otwock|52.106|21.261
Bieńczyce|50.088|20.028
Żyrardów|52.049|20.446
Świnoujście|53.911|14.247
Bolesławiec|51.264|15.570
Nowa Sól|51.803|15.717
Świdnik|51.219|22.696
Chrzanów|50.135|19.402
Knurów|50.220|18.651
Sanok|49.556|22.206
Mikołów|50.171|18.904
Chojnice|53.696|17.557
Żary|51.642|15.137
Szczecinek|53.708|16.699
Sochaczew|52.229|20.238
Brzeg|50.861|17.467
Jasło|49.745|21.473
Olkusz|50.281|19.565
Kwidzyn|53.725|18.931
Mińsk Mazowiecki|52.179|21.573
Oleśnica|51.213|17.390
Malbork|54.036|19.027
Wołomin|52.340|21.242
Piaseczno|52.081|21.024
Włochy|52.179|20.946
Kraśnik|50.924|22.227
Cieszyn|49.751|18.632
Jarosław|50.016|22.678
Lębork|54.539|17.750
Sopot|54.442|18.560
Czechowice-Dziedzice|49.913|19.005
Police|53.552|14.572
Czeladź|50.315|19.078
Oświęcim|50.034|19.210
Dzierżoniów|50.728|16.651
Nowy Targ|49.478|20.032
Ostróda|53.697|19.965
Myszków|50.575|19.325
Zgorzelec|51.149|15.008
Oława|50.947|17.293
Iława|53.596|19.568
Żywiec|49.685|19.192
Karłowice-Różanka|51.137|17.043
Pilczyce-Kozanów-Popowice Północne|51.131|16.977
Ołbin|51.121|17.053
Łuków|51.929|22.380
Śrem|52.089|17.015
Giżycko|54.038|21.764
Ujeścisko-Łostowice|54.324|18.603
Łowicz|52.107|19.945
Augustów|53.843|22.980
Psie Pole Zawidawie|51.148|17.114
Turek|52.015|18.501
Mława|53.113|20.384
Bielawa|50.691|16.623
Krotoszyn|51.699|17.437
Bochnia|49.969|20.430
Swarzędz|52.413|17.085
Grzegórzki|50.064|19.968
Czerwionka-Leszczyny|50.150|18.678
Września|52.325|17.565
Gorlice|49.656|21.160
Gierłoż|54.081|21.496
Nowy Dwór Mazowiecki|52.430|20.717
Kętrzyn|54.077|21.375
Brodnica|53.260|19.397
Zakopane|49.299|19.949
Biłgoraj|50.541|22.722
Grodzisk Mazowiecki|52.104|20.634
Wyszków|52.593|21.458
Bielsk Podlaski|52.765|23.186
Luboń|52.347|16.893
Szczytno|53.563|20.987
Kluczbork|50.973|18.218
Wałcz|53.278|16.471
Świecie|53.410|18.447
Żagań|51.618|15.315
Kłodzko|50.435|16.661
Wągrowiec|52.808|17.200
Jarocin|51.973|17.503
Pszczyna|49.980|18.954
Sandomierz|50.683|21.749
Nowa Ruda|50.580|16.502
Gądów-Popowice Południowe|51.127|16.970
Białogard|54.007|15.988
Przymorze Wielkie|54.412|18.598
Osiedle Powstańców Śląskich|51.093|17.021
Kościan|52.088|16.649
Jawor|51.051|16.193
Lubliniec|50.669|18.684
Skawina|49.975|19.829
Pruszcz Gdański|54.262|18.636
Koło|52.200|18.639
Bartoszyce|54.254|20.808
Ząbki|52.293|21.105
Prudnik|50.321|17.575
Kościerzyna|54.122|17.981
Piastów|52.184|20.840
Świebodzice|50.860|16.320
Marki|52.321|21.105
Nadodrze|51.125|17.031
Zambrów|52.986|22.243
Lubartów|51.460|22.610
Grajewo|53.647|22.455
Ostrów Mazowiecka|52.802|21.895
Opoczno|51.376|20.278
Goleniów|53.564|14.829
Lubań|51.120|15.288
Płońsk|52.623|20.376
Hajnówka|52.743|23.581
Łaziska Górne|50.150|18.842
Mrągowo|53.864|21.305
Andrychów|49.855|19.338
Rembertów|52.261|21.164
Rydułtowy|50.059|18.417
Gajowice|51.096|17.002
Środa Wielkopolska|52.228|17.276
Świebodzin|52.248|15.534
Kamienna Góra|50.783|16.030
Łęczna|51.301|22.881
Wieluń|51.221|18.570
Polkowice|51.504|16.073
Rawicz|51.609|16.859
Gryfino|53.252|14.488
Krzyki-Partynice|51.064|17.002
Działdowo|53.240|20.170
Gostyń|51.882|17.012
Końskie|51.192|20.406
Ozorków|51.963|19.291
Chełmno|53.349|18.425
Przedmieście Oławskie|51.102|17.048
Aleksandrów Łódzki|51.820|19.304
Tomaszów Lubelski|50.448|23.416
Strzelce Opolskie|50.511|18.301
Wesoła|52.255|21.224
Pionki|51.476|21.450
Biskupin-Sępolno-Dąbie-Bartoszowice|51.108|17.091
Chodzież|52.995|16.920
Bieruń|50.090|19.093
Nakło nad Notecią|53.142|17.602
Krasnystaw|50.985|23.174
Kęty|49.882|19.223
Wadowice|49.883|19.493
Pisz|53.627|21.813
Gaj|51.080|17.040
Sokółka|53.407|23.502
Pułtusk|52.703|21.083
Pyskowice|50.400|18.633
Gostynin|52.429|19.462
Sierpc|52.857|19.669
Trzebinia|50.159|19.470
Huby|51.089|17.041
Wieliczka|49.987|20.065
Międzyrzecz|52.445|15.578
Hrubieszów|50.805|23.893
Szamotuły|52.612|16.578
Łask|51.591|19.133
Szczepin|51.116|17.010
Orzesze|50.156|18.779
Sulejówek|52.252|21.269
Złotów|53.363|17.041
Braniewo|54.380|19.820
Konstantynów Łódzki|51.748|19.326
Krapkowice|50.475|17.965
Łańcut|50.069|22.229
Sokołów Podlaski|52.407|22.253
Reda|54.605|18.347
Sulechów|52.084|15.625
Oborniki|52.647|16.814
Józefów|52.137|21.236
Libiąż|50.104|19.316
Kostrzyn nad Odrą|52.587|14.650
Dęblin|51.559|21.848
Rawa Mazowiecka|51.764|20.255
Myślenice|49.834|19.938
Kobyłka|52.340|21.196
Pleszew|51.896|17.785
Słubice|52.351|14.561
Zielonka|52.304|21.160
Radlin|50.050|18.476
Radzionków|50.400|18.902
Międzyrzec Podlaski|51.986|22.782
Busko-Zdrój|50.471|20.719
Kozienice|51.583|21.548
Trzcianka|53.041|16.456
Brzesko|49.969|20.606
Jędrzejów|50.639|20.305
Boguszów-Gorce|50.755|16.205
Bytów|54.171|17.492
Gryfice|53.916|15.200
Przasnysz|53.019|20.880
Nowogard|53.674|15.116
Gubin|51.950|14.728
Rypin|53.066|19.409
Konstancin-Jeziorna|52.094|21.118
Lidzbark Warmiński|54.126|20.580
Bogatynia|50.907|14.956
Łapy|52.991|22.884
Namysłów|51.076|17.723
Lędziny|50.143|19.131
Ustka|54.580|16.862
Staszów|50.563|21.166
Strzegom|50.963|16.350
Radzyń Podlaski|51.783|22.617
Osowa|54.431|18.467
Olecko|54.034|22.507
Garwolin|51.897|21.615
Przeworsk|50.059|22.494
Milanówek|52.119|20.672
Choszczno|53.169|15.421
Świdwin|53.775|15.777
Ustroń|49.722|18.802
Nisko|50.520|22.140
Złotoryja|51.126|15.920
Łęczyca|52.060|19.200
Siemiatycze|52.427|22.862
Chełmża|53.185|18.605
Jelcz Laskowice|51.021|17.316
Łomianki|52.334|20.886
Ropczyce|50.052|21.609
Nowy Tomyśl|52.319|16.128
Solec Kujawski|53.084|18.226
Głuchołazy|50.315|17.384
Głowno|51.965|19.716
Ząbkowice Śląskie|50.590|16.812
Kartuzy|54.334|18.197
Cieplice Śląskie Zdrój|50.865|15.684
Lubsko|51.785|14.972
Przymorze Małe|54.410|18.578
Władysławowo|54.791|18.401
Grójec|51.863|20.868
Nowy Dwór|51.115|16.956
Lipno|52.844|19.179
Kępno|51.278|17.989
Skoczów|49.801|18.788
Morąg|53.917|19.926
Limanowa|49.706|20.422
Nidzica|53.361|20.427
Oliwa|54.407|18.554
Żabianka-Wejhera-Jelitkowo-Tysiąclecia|54.423|18.574
Słupca|52.287|17.872
Wschowa|51.807|16.317
Ostrzeszów|51.426|17.934
Barlinek|52.995|15.219
Chojnów|51.274|15.937
Orunia-Św. Wojciech-Lipce|54.315|18.637
Wilanów|52.163|21.087
Pszów|50.040|18.395
Żnin|52.850|17.720
Szerszenie|52.398|22.956
Leżajsk|50.263|22.419
Wąbrzeźno|53.280|18.948
Przedmieście Świdnickie|51.101|17.035
Grodzisk Wielkopolski|52.228|16.365
Dębno|52.739|14.698
Gołdap|54.306|22.304
Głubczyce|50.201|17.829
Wolsztyn|52.116|16.117
Tuchola|53.588|17.859
Sławno|54.363|16.679
Zdzieszowice|50.425|18.123
Człuchów|53.667|17.359
Koluszki|51.739|19.820
Złocieniec|53.533|16.011
Darłowo|54.421|16.411
Plac Grunwaldzki|51.112|17.060
Grabiszyn-Grabiszynek|51.094|16.982
Włodawa|51.550|23.550
Muchobór Wielki|51.097|16.945
Rabka-Zdrój|49.609|19.967
Golub-Dobrzyń|53.111|19.054
Kłobuck|50.901|18.937
Pyrzyce|53.146|14.893
Zlote Lany|49.814|19.072
Maślice|51.158|16.927
Szprotawa|51.566|15.537
Góra|51.666|16.535
Lubaczów|50.157|23.123
Węgrów|52.400|22.016
Brzeg Dolny|51.273|16.708
Mogilno|52.658|17.956
Zaspa-Rozstaje|54.397|18.613
Wolin|53.842|14.615
Strzelin|50.782|17.065
Zaspa-Młyniec|54.391|18.598
Mosina|52.245|16.847
Brwinów|52.143|20.717
Aleksandrów Kujawski|52.877|18.693
Brzeziny|51.800|19.751
Wołów|51.337|16.644
Krynica-Zdrój|49.422|20.959
Pasłęk|54.062|19.659
Trzebnica|51.311|17.063
Błonie|52.199|20.617
Krosno Odrzańskie|52.055|15.099
Szydłowiec|51.228|20.861
Myślibórz|52.924|14.868
Kozy|49.848|19.149
Borek|51.084|17.009
Węgorzewo|54.216|21.737
Janów Lubelski|50.707|22.410
Pińczów|50.521|20.526
Miechów|50.356|20.028
Czarnków|52.902|16.564
Nowa Dęba|50.430|21.751
Wronki|52.711|16.380
Puck|54.718|18.408
Wisła|49.656|18.859
Milicz|51.528|17.271
Dąbrowa Tarnowska|50.175|20.986
Drawsko Pomorskie|53.531|15.810
Warka|51.784|21.191
Nowe Miasto Lubawskie|53.421|19.595
Międzychód|52.599|15.897
Koronowo|53.314|17.937
Miastko|54.003|16.983
Brzeszcze|49.982|19.152
Bukowno|50.265|19.460
Kowary|50.793|15.836
Rogoźno|52.752|16.990
Ciechocinek|52.879|18.795
Syców|51.308|17.720
Góra Kalwaria|51.977|21.215
Włoszczowa|50.853|19.966
Kolno|53.411|21.929
Łobez|53.639|15.621
Mońki|53.405|22.798
Drezdenko|52.838|15.831
Dobre Miasto|53.987|20.397
Kolbuszowa|50.244|21.776
Bystrzyca Kłodzka|50.302|16.642
Biskupiec|53.865|20.957
Trzebiatów|54.061|15.265
Karczew|52.077|21.250
Parczew|51.640|22.901
Kokoszki|54.356|18.491
Olesno|50.877|18.421
Kudowa-Zdrój|50.443|16.244
Sulęcin|52.444|15.117
Poniatowa|51.180|22.131
Skwierzyna|52.599|15.507
Wielki Kack|54.468|18.488
Murowana Goślina|52.575|17.009
Krzeszowice|50.142|19.632
Maków Mazowiecki|52.865|21.101
Strzelce Krajeńskie|52.877|15.530
Ozimek|50.679|18.214
Pawłowice|49.961|18.718
Blachownia|50.780|18.964
Nadarzyn|52.090|20.800
Nowy Dwór Gdański|54.213|19.118
Sucha Beskidzka|49.742|19.594
Sztum|53.921|19.031
Kożuchów|51.746|15.595
Lwówek Śląski|51.111|15.586
Ryki|51.626|21.933
Ustrzyki Dolne|49.430|22.594
Czarna Białostocka|53.305|23.281
Kruszwica|52.676|18.331
Wasilków|53.199|23.208
Orneta|54.115|20.133
Pieszyce|50.713|16.582
Czersk|53.796|17.976
Niepołomice|50.041|20.223
Jagodno|51.052|17.059
Ziębice|50.601|17.041
Lubawa|53.504|19.750
Sępólno Krajeńskie|53.452|17.532
Szubin|53.010|17.740
Wysokie Mazowieckie|52.917|22.517
Suchedniów|51.048|20.829
Janikowo|52.753|18.113
Wolbrom|50.380|19.758
Puszczykowo|52.286|16.849
Tarnogaj|51.082|17.063
Chełmek|50.102|19.248
Kamień Pomorski|53.968|14.773
Żuromin|53.066|19.909
Żychlin|52.244|19.626
Opalenica|52.309|16.413
Kostrzyn|52.398|17.228
Stary Sącz|49.564|20.635
Wojkowice|50.365|19.037
Środa Śląska|51.164|16.595
Stare Miasto|51.110|17.037
Hałcnów|49.850|19.100
Radzymin|52.416|21.184
Opole Lubelskie|51.148|21.969
Strzyżów|49.871|21.794
Poręba|50.488|19.339
Wieruszów|51.295|18.155
Połczyn-Zdrój|53.764|16.096
Pobiedziska|52.478|17.288
Kalety|50.563|18.893
Grodków|50.698|17.384
Mierzyn|53.430|14.465
Prabuty|53.755|19.205
Nowy Port|54.402|18.668
Jastrowie|53.420|16.818
Oborniki Śląskie|51.301|16.915
Zawadzkie|50.605|18.485
Pelplin|53.928|18.698
Ożarów Mazowiecki|52.210|20.797
Chocianów|51.419|15.902
Lidzbark|53.263|19.827
Połaniec|50.433|21.281
Praszka|51.054|18.453
Paczków|50.464|17.007
Imielin|50.145|19.186
Zwoleń|51.355|21.588
Gorzyce|50.667|21.840
Zelów|51.465|19.220
Bieruń Nowy|50.073|19.182
Osiek|49.951|19.264
Poddębice|51.893|18.957
Trzemeszno|52.561|17.823
Brzozów|49.695|22.019
Witkowo|52.440|17.773
Pniewy|52.509|16.257
Barcin|52.866|17.946
Olsztynek|53.584|20.285
Muchobór Mały|51.109|16.969
Mszana Dolna|49.674|20.080
Tłuszcz|52.431|21.436
Nasielsk|52.589|20.806
Kleczków|51.128|17.028
Chojna|52.964|14.428
Białobrzegi|51.647|20.950
Barczewo|53.831|20.691
Gniewkowo|52.895|18.408
Łosice|52.211|22.718
Kórnik|52.248|17.089
Zbąszyń|52.251|15.925
Łazy|50.428|19.395
Tuszyn|51.609|19.530
Raszyn|52.156|20.923
Sędziszów Małopolski|50.071|21.701
Mikuszowice|49.781|19.053
Sierakowice|54.346|17.893
Bolszewo|54.618|18.176
Luzino|54.566|18.109
Szklarska Poręba|50.826|15.523
Polanica-Zdrój|50.404|16.513
Bełżyce|51.174|22.280
Ołtaszyn|51.062|17.029
Skarszewy|54.069|18.444
Czaplinek|53.558|16.233
Łodygowice|49.730|19.139
Sobótka|50.900|16.744
Sławków|50.299|19.390
Głuszyca|50.687|16.372
Rakszawa|50.161|22.239
Gryfów Śląski|51.031|15.420
Twardogóra|51.365|17.469
Witnica|52.673|14.898
Opatów|50.801|21.425
Sędziszów|50.566|20.056
Rudnik nad Sanem|50.442|22.249
Gniew|53.836|18.823
Piława Górna|50.684|16.744
Pajęczno|51.144|18.996
Jaworze|49.794|18.948
Żarów|50.941|16.495
Kłodawa|52.254|18.914
Tuchów|49.895|21.054
Koźmin Wielkopolski|51.827|17.454
Sianów|54.226|16.291
Jabłonna|52.379|20.917
Żmigród|51.467|16.906
Piechowice|50.850|15.599
Wilkowice|49.763|19.090
Żukowo|54.342|18.365
Rzepin|52.346|14.832
Przemków|51.525|15.794
Łochów|52.531|21.682
Lubawka|50.705|16.000
Księże|51.075|17.086
Sułkowice|49.841|19.801
Sulejów|51.354|19.885
Goczałkowice Zdrój|49.945|18.969
Koniecpol|50.775|19.689
Niemodlin|50.642|17.619
Kietrz|50.080|18.004
Krzyż Wielkopolski|52.881|16.011
Ksawerów|51.680|19.400
Mszczonów|51.974|20.521
Nowa Sarzyna|50.321|22.345
Działoszyn|51.117|18.865
Wołczyn|51.018|18.050
Polanowice-Poświętne-Ligota|51.160|17.039
Zawoja|49.644|19.542
Stronie Śląskie|50.296|16.874
Przysucha|51.359|20.629
Dobczyce|49.881|20.089
Proszowice|50.193|20.289
Lądek-Zdrój|50.344|16.879
Nowe|53.649|18.727
Buk|52.355|16.520
Korczyna|49.716|21.809
Sieraków|52.651|16.080
Gogolin|50.492|18.020
Wieleń|52.895|16.171
Dynów|49.815|22.234
Matarnia|54.386|18.473
Dąbrowa Białostocka|53.654|23.348
Czarne|53.684|16.938
Szczawnica|49.424|20.485
Lewin Brzeski|50.749|17.617
Terespol|52.075|23.616
Orzysz|53.810|21.948
Grybów|49.624|20.948
Białe Błota|53.095|17.916
Więcbork|53.354|17.491
Strzelno|52.628|18.172
Stąporków|51.138|20.572
Klucze|50.336|19.562
Sejny|54.108|23.347
Ścinawa|51.416|16.425
Plewiska|52.367|16.810
Szczyrk|49.717|19.032
Brenna|49.726|18.902
Karlino|54.035|15.877
Boguchwała|49.985|21.945
Grudki|53.095|23.668
Pieńsk|51.249|15.047
Piwniczna-Zdrój|49.441|20.714
Pakość|52.802|18.085
Radziejów|52.625|18.528
Głogówek|50.354|17.864
Maków Podhalański|49.730|19.677
Lipsko|51.160|21.649
Lesko|49.470|22.330
Kazimierza Wielka|50.266|20.494
Chełm Śląski|50.108|19.196
Jedlicze|49.717|21.649
Stęszew|52.284|16.701
Susz|53.717|19.336
Szczawno-Zdrój|50.804|16.257
Kuźniki|51.125|16.951
Czaniec|49.851|19.254
Śmigiel|52.013|16.527
Dzierzgoń|53.922|19.347
Chocznia|49.874|19.454
Międzyzdroje|53.929|14.451
Kuźnia Raciborska|50.201|18.311
Radymno|49.947|22.824
Głogów Małopolski|50.151|21.963
Choroszcz|53.143|22.989
Czerwonak|52.465|16.982
Kąty Wrocławskie|51.031|16.767
Siewierz|50.467|19.230
Lesznowola|52.091|20.935
Jeżowe|50.375|22.127
Bolków|50.922|16.101
Bychawa|51.016|22.533
Ornontowice|50.194|18.754
Gościcino|54.605|18.155
Stryszawa|49.713|19.522
Wyrzysk|53.153|17.268
Szczebrzeszyn|50.695|22.980
Debrzno|53.538|17.236
Jaworzyna Śląska|50.913|16.432
Szczytna|50.413|16.447
Reszel|54.050|21.146
Małkinia Górna|52.692|22.028
Jordanów|49.649|19.830
Oleszyce|50.167|23.035
Otmuchów|50.466|17.173
Markłowice|50.017|18.521
Żołynia|50.162|22.308
Komorniki|52.340|16.810
Strzałkowo|52.307|17.818
Komorów|52.146|20.816
Zagórz|49.515|22.267
Iłża|51.163|21.240
Nowogród Bobrzański|51.799|15.235
Janowiec Wielkopolski|52.756|17.490
Mysłakowice|50.841|15.779
Czempiń|52.144|16.764
Strzyża|54.386|18.586
Zbąszynek|52.243|15.817
Bierutów|51.124|17.546
Jedlina-Zdrój|50.720|16.346
Zebrzydowice|49.878|18.611
Ludwin|51.346|22.906
Piotrków Kujawski|52.551|18.499
Muszyna|49.357|20.897
Wieprz|49.891|19.357
Krzemieniewo|51.859|16.834
Karpacz|50.777|15.756
Jadowniki|49.959|20.644
Nowe Skalmierzyce|51.710|17.993
Odolanów|51.574|17.674
Ciechanowiec|52.678|22.498
Górowo Iławeckie|54.286|20.489
Pcim|49.752|19.971
Istebna|49.563|18.906
Łaskarzew|51.790|21.591
Duszniki-Zdrój|50.403|16.391
Jasienica|49.813|18.922
Budzyń|52.890|16.988
Zator|49.996|19.438
Czarny Bór|50.771|16.131
Jabłonka|49.480|19.694
Rędziny|50.859|19.216
Olszyna|51.067|15.372
Jabłoń Dąbrowa|52.910|22.697
Brusy|53.884|17.718
Ruciane-Nida|53.642|21.540
Kcynia|52.992|17.488
Kobiór|50.061|18.935
Żurawica|49.823|22.789
Bulowice|49.877|19.289
Ożarów|50.888|21.667
Zabierzów|50.114|19.798
Raciąż|52.782|20.118
Pisarzowice|49.884|19.146
Leśna|51.024|15.264
Krośniewice|52.256|19.170
Słopnice|49.685|20.343
Śliwice|53.709|18.174
Biecz|49.736|21.263
Radziechowy|49.647|19.131
Pilzno|49.979|21.292
Supraśl|53.205|23.339
Brześć Kujawski|52.605|18.902
Korsze|54.170|21.139
Dobrzeń Wielki|50.768|17.847
Gdów|49.908|20.199
Kobylnica|54.440|16.998
Zduny|51.646|17.377
Świeradów-Zdrój|50.909|15.343
Wożniki|50.589|19.060
Józefosław|52.100|21.046
Mieroszów|50.666|16.189
Krzepice|50.971|18.729
Rejowiec Fabryczny|51.114|23.247
Koszęcin|50.634|18.841
Ogrodzieniec|50.452|19.520
Ligota|49.899|18.951
Łabiszyn|52.952|17.920
Milówka|49.555|19.091
Kalwaria Zebrzydowska|49.868|19.677
Poraj|50.678|19.215
Bestwina|49.897|19.058
Bytom Odrzański|51.731|15.824
Nowy Staw|54.136|19.009
Jasień|51.751|15.014
Golina|52.243|18.093
Cięcina|49.602|19.141
Suchy Las|52.473|16.877
Bobolice|53.955|16.589
Żarki|50.625|19.364
Lipowa|49.676|19.094
Resko|53.773|15.406
Borne Sulinowo|53.577|16.534
Mrocza|53.243|17.604
Słomniki|50.240|20.082
Pietrzykowice|49.696|19.160
Humniska|49.675|22.054
Tułowice|50.596|17.653
Kazimierz Biskupi|52.311|18.166
Pilawa|51.959|21.531
Siechnice|51.034|17.147
Gilowice|49.713|19.310
Szamocin|53.028|17.127
Chęciny|50.800|20.462
Żabno|50.133|20.886
Siepraw|49.914|19.959
Tarnowo Podgórne|52.470|16.660
Węgierska Górka|49.608|19.116
Aniołki|54.359|18.633
Kleczew|52.371|18.177
Kadzidło|53.234|21.465
Biały Dunajec|49.374|20.009
Kamieniec Ząbkowicki|50.525|16.879
Nałęczów|51.286|22.215
Sułoszowa|50.268|19.733
Czerwieńsk|52.013|15.423
Suszec|50.030|18.792
Babimost|52.165|15.828
Zawidów|51.025|15.062
Lipa Piotrowska|51.174|16.994
Szczucin|50.310|21.074
Lipiany|53.003|14.969
Mirsk|50.971|15.386
Hel|54.604|18.804
Skaryszew|51.311|21.252
Raba Wyżna|49.567|19.880
Kalisz Pomorski|53.299|15.906
Buczkowice|49.729|19.069
Jodłowa|49.872|21.279
Lipnica Wielka|49.474|19.639
Markowa|50.026|22.332
Rybie|52.152|20.937
Jeleśnia|49.642|19.327
Giedlarowa|50.227|22.406
Płoty|53.802|15.267
Żelechów|51.811|21.897
Kowalewo Pomorskie|53.154|18.899
Krobia|51.774|16.982
Zacisze-Zalesie-Szczytniki|51.114|17.074
Gąbin|52.398|19.735
Pszczółki|54.173|18.698
Goleszów|49.736|18.737
Sława|51.876|16.072
Nowogrodziec|51.195|15.399
Biała Piska|53.612|22.063
Serock|52.510|21.069
Dobrodzień|50.729|18.445
Celestynów|52.061|21.391
Baniocha|52.017|21.140
Cmolas|50.295|21.744
Osiek nad Notecią|53.120|17.291
Płaza|50.100|19.465
Bielany Wrocławskie|51.040|16.970
Duchnice|52.200|20.830
Długołęka|51.180|17.190
Gądki|52.310|17.050
Głuchowo|52.350|16.770
Halinów|52.230|21.360
Janki|52.130|20.870
Jasin|52.410|17.090
Jasionka|50.110|22.050
Kokotów|50.020|20.080
Konotopa|52.210|20.820
Kowale|54.310|18.560
Lisi Ogon|53.120|17.870
Macierzysz|52.220|20.840
Magnice|51.020|16.960
Modlniczka|50.120|19.850
Moszna-Parcela|52.190|20.790
Nowa Wieś Wrocławska|51.046|16.916
Nowy Konik|52.210|21.310
Pass|52.211|20.584
Robakowo|52.320|17.070
Rzgów|51.663|19.489
Sady|52.440|16.720
Sokołów|52.140|20.860
Stryków|51.901|19.602
Sękocin Nowy|52.110|20.880
Teresin|52.200|20.420
Ujrzanów|52.150|22.330
Wola Bykowska|51.430|19.670
Wolica|52.130|20.870
Wypędy|52.120|20.900
Zaczernie|50.100|22.030
Zakroczym|52.433|20.612
Łozienica|53.500|14.750
Święcice|52.220|20.740
Żerniki|52.330|17.050
"""
}
