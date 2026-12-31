{ Data for Clermont.Faker. UTF-8 file }

const
  PtMale: array[0..49] of string = (
    'Miguel', 'Arthur', 'Gael', 'Heitor', 'Theo', 'Davi', 'Gabriel', 'Bernardo', 'Samuel', 'João', 'Pedro',
    'Lucas', 'Mateus', 'Rafael', 'Gustavo', 'Felipe', 'Bruno', 'Carlos', 'Eduardo', 'Fernando', 'André',
    'Antônio', 'Caio', 'Daniel', 'Diego', 'Fábio', 'Henrique', 'Igor', 'Jorge', 'José', 'Leonardo', 'Luiz',
    'Marcelo', 'Marcos', 'Otávio', 'Paulo', 'Renato', 'Ricardo', 'Rodrigo', 'Sérgio', 'Thiago', 'Vinícius',
    'Vitor', 'Wagner', 'Breno', 'Murilo', 'Enzo', 'Benício', 'Nicolas', 'César');
  PtFemale: array[0..49] of string = (
    'Helena', 'Alice', 'Laura', 'Maria', 'Valentina', 'Heloísa', 'Maitê', 'Júlia', 'Lorena', 'Lívia', 'Sophia',
    'Ana', 'Beatriz', 'Camila', 'Carolina', 'Cláudia', 'Cristina', 'Daniela', 'Débora', 'Eduarda', 'Fernanda',
    'Gabriela', 'Giovana', 'Isabela', 'Jéssica', 'Joana', 'Juliana', 'Larissa', 'Letícia', 'Luana', 'Luciana',
    'Manuela', 'Marina', 'Mariana', 'Natália', 'Patrícia', 'Paula', 'Priscila', 'Rafaela', 'Renata', 'Sandra',
    'Sabrina', 'Simone', 'Tatiana', 'Vanessa', 'Vitória', 'Yasmin', 'Cecília', 'Elisa', 'Antonella');
  PtLast: array[0..67] of string = (
    'Silva', 'Santos', 'Oliveira', 'Souza', 'Rodrigues', 'Ferreira', 'Alves', 'Pereira', 'Lima', 'Gomes', 'Costa',
    'Ribeiro', 'Martins', 'Carvalho', 'Almeida', 'Lopes', 'Soares', 'Fernandes', 'Vieira', 'Barbosa', 'Rocha',
    'Dias', 'Nascimento', 'Andrade', 'Moreira', 'Nunes', 'Marques', 'Machado', 'Mendes', 'Freitas', 'Cardoso',
    'Ramos', 'Gonçalves', 'Santana', 'Teixeira', 'Araújo', 'Pinto', 'Correia', 'Cavalcanti', 'Monteiro', 'Moura',
    'Campos', 'Batista', 'Duarte', 'Farias', 'Peixoto', 'Queiroz', 'Rezende', 'Sales', 'Tavares', 'Aguiar',
    'Barros', 'Borges', 'Brito', 'Castro', 'Cunha', 'Esteves', 'Fontes', 'Guimarães', 'Leal', 'Macedo', 'Neves',
    'Pacheco', 'Prado', 'Salazar', 'Valente', 'Xavier', 'Zanella');
  EnMale: array[0..39] of string = (
    'James', 'John', 'Robert', 'Michael', 'William', 'David', 'Richard', 'Joseph', 'Thomas', 'Charles', 'Daniel',
    'Matthew', 'Anthony', 'Mark', 'Steven', 'Paul', 'Andrew', 'Joshua', 'Kevin', 'Brian', 'George', 'Edward',
    'Ronald', 'Timothy', 'Jason', 'Jeffrey', 'Ryan', 'Jacob', 'Gary', 'Nicholas', 'Eric', 'Jonathan', 'Stephen',
    'Larry', 'Justin', 'Scott', 'Brandon', 'Benjamin', 'Samuel', 'Gregory');
  EnFemale: array[0..39] of string = (
    'Mary', 'Patricia', 'Jennifer', 'Linda', 'Elizabeth', 'Barbara', 'Susan', 'Jessica', 'Sarah', 'Karen', 'Lisa',
    'Nancy', 'Betty', 'Sandra', 'Margaret', 'Ashley', 'Kimberly', 'Emily', 'Donna', 'Michelle', 'Carol', 'Amanda',
    'Melissa', 'Deborah', 'Stephanie', 'Rebecca', 'Laura', 'Sharon', 'Cynthia', 'Kathleen', 'Amy', 'Angela',
    'Shirley', 'Anna', 'Brenda', 'Pamela', 'Emma', 'Nicole', 'Helen', 'Samantha');
  EnLast: array[0..49] of string = (
    'Smith', 'Johnson', 'Williams', 'Brown', 'Jones', 'Garcia', 'Miller', 'Davis', 'Wilson', 'Anderson', 'Taylor',
    'Thomas', 'Moore', 'Jackson', 'Martin', 'Lee', 'Thompson', 'White', 'Harris', 'Clark', 'Lewis', 'Robinson',
    'Walker', 'Young', 'Allen', 'King', 'Wright', 'Scott', 'Hill', 'Green', 'Adams', 'Nelson', 'Baker', 'Hall',
    'Campbell', 'Mitchell', 'Carter', 'Roberts', 'Phillips', 'Evans', 'Turner', 'Parker', 'Collins', 'Edwards',
    'Stewart', 'Morris', 'Murphy', 'Cook', 'Rogers', 'Reed');
  PtTitleMale: array[0..2] of string = (
    'Sr.', 'Dr.', 'Prof.');
  PtTitleFemale: array[0..3] of string = (
    'Sra.', 'Srta.', 'Dra.', 'Profa.');
  EnTitleFemale: array[0..2] of string = (
    'Mrs.', 'Ms.', 'Miss');
  PtJob: array[0..29] of string = (
    'Analista de Sistemas', 'Contador', 'Programador', 'Vendedor', 'Gerente de Projetos', 'Engenheiro Civil',
    'Advogado', 'Médico', 'Enfermeiro', 'Professor', 'Arquiteto', 'Designer', 'Eletricista', 'Mecânico',
    'Motorista', 'Farmacêutico', 'Dentista', 'Psicólogo', 'Nutricionista', 'Veterinário', 'Jornalista',
    'Fotógrafo', 'Cozinheiro', 'Padeiro', 'Recepcionista', 'Assistente Administrativo', 'Técnico em Informática',
    'Economista', 'Biólogo', 'Publicitário');
  EnJob: array[0..29] of string = (
    'Accountant', 'Software Developer', 'Sales Manager', 'Project Manager', 'Civil Engineer', 'Lawyer',
    'Physician', 'Registered Nurse', 'Teacher', 'Architect', 'Graphic Designer', 'Electrician', 'Mechanic',
    'Truck Driver', 'Pharmacist', 'Dentist', 'Psychologist', 'Dietitian', 'Veterinarian', 'Journalist',
    'Photographer', 'Chef', 'Baker', 'Receptionist', 'Economist', 'Biologist', 'Data Analyst', 'Librarian',
    'Plumber', 'Pilot');
  PtStreet: array[0..6] of string = (
    'Rua', 'Avenida', 'Travessa', 'Alameda', 'Praça', 'Largo', 'Rodovia');
  EnStreet: array[0..7] of string = (
    'Street', 'Avenue', 'Road', 'Lane', 'Drive', 'Boulevard', 'Court', 'Way');
  PtUnit: array[0..4] of string = (
    'Apto', 'Bloco', 'Sala', 'Casa', 'Fundos');
  PtArea: array[0..5] of string = (
    'Jardim', 'Vila', 'Parque', 'Residencial', 'Bairro', 'Conjunto');
  EnArea: array[0..4] of string = (
    'Heights', 'Park', 'Village', 'Hills', 'Gardens');
  PtCity: array[0..39] of string = (
    'São Paulo', 'Rio de Janeiro', 'Belo Horizonte', 'Salvador', 'Fortaleza', 'Curitiba', 'Manaus', 'Recife',
    'Porto Alegre', 'Belém', 'Goiânia', 'Campinas', 'São Luís', 'Maceió', 'Natal', 'Teresina', 'João Pessoa',
    'Aracaju', 'Cuiabá', 'Florianópolis', 'Vitória', 'Palmas', 'Uberlândia', 'Ribeirão Preto', 'Sorocaba',
    'Joinville', 'Londrina', 'Maringá', 'Santos', 'Niterói', 'Juiz de Fora', 'Caxias do Sul', 'Blumenau', 'Bauru',
    'Piracicaba', 'Jundiaí', 'Petrolina', 'Feira de Santana', 'Campina Grande', 'Vila Velha');
  EnCity: array[0..29] of string = (
    'New York', 'Los Angeles', 'Chicago', 'Houston', 'Phoenix', 'Philadelphia', 'San Antonio', 'San Diego',
    'Dallas', 'Austin', 'Columbus', 'Charlotte', 'Indianapolis', 'Seattle', 'Denver', 'Boston', 'Nashville',
    'Detroit', 'Portland', 'Memphis', 'Louisville', 'Baltimore', 'Milwaukee', 'Tucson', 'Fresno', 'Sacramento',
    'Atlanta', 'Miami', 'Oakland', 'Minneapolis');
  { State of each city above, in the same order }
  PtCityState: array[0..39] of string = (
    'SP', 'RJ', 'MG', 'BA', 'CE', 'PR', 'AM', 'PE', 'RS', 'PA', 'GO', 'SP', 'MA', 'AL', 'RN', 'PI', 'PB', 'SE',
    'MT', 'SC', 'ES', 'TO', 'MG', 'SP', 'SP', 'SC', 'PR', 'PR', 'SP', 'RJ', 'MG', 'RS', 'SC', 'SP', 'SP', 'SP',
    'PE', 'BA', 'PB', 'ES');
  EnCityState: array[0..29] of string = (
    'NY', 'CA', 'IL', 'TX', 'AZ', 'PA', 'TX', 'CA', 'TX', 'TX', 'OH', 'NC', 'IN', 'WA', 'CO', 'MA', 'TN', 'MI',
    'OR', 'TN', 'KY', 'MD', 'WI', 'AZ', 'CA', 'CA', 'GA', 'FL', 'CA', 'MN');
  PtState: array[0..26] of string = (
    'Acre', 'Alagoas', 'Amapá', 'Amazonas', 'Bahia', 'Ceará', 'Distrito Federal', 'Espírito Santo', 'Goiás',
    'Maranhão', 'Mato Grosso', 'Mato Grosso do Sul', 'Minas Gerais', 'Pará', 'Paraíba', 'Paraná', 'Pernambuco',
    'Piauí', 'Rio de Janeiro', 'Rio Grande do Norte', 'Rio Grande do Sul', 'Rondônia', 'Roraima',
    'Santa Catarina', 'São Paulo', 'Sergipe', 'Tocantins');
  PtStateAbbr: array[0..26] of string = (
    'AC', 'AL', 'AP', 'AM', 'BA', 'CE', 'DF', 'ES', 'GO', 'MA', 'MT', 'MS', 'MG', 'PA', 'PB', 'PR', 'PE', 'PI',
    'RJ', 'RN', 'RS', 'RO', 'RR', 'SC', 'SP', 'SE', 'TO');
  EnState: array[0..49] of string = (
    'Alabama', 'Alaska', 'Arizona', 'Arkansas', 'California', 'Colorado', 'Connecticut', 'Delaware', 'Florida',
    'Georgia', 'Hawaii', 'Idaho', 'Illinois', 'Indiana', 'Iowa', 'Kansas', 'Kentucky', 'Louisiana', 'Maine',
    'Maryland', 'Massachusetts', 'Michigan', 'Minnesota', 'Mississippi', 'Missouri', 'Montana', 'Nebraska',
    'Nevada', 'New Hampshire', 'New Jersey', 'New Mexico', 'New York', 'North Carolina', 'North Dakota', 'Ohio',
    'Oklahoma', 'Oregon', 'Pennsylvania', 'Rhode Island', 'South Carolina', 'South Dakota', 'Tennessee', 'Texas',
    'Utah', 'Vermont', 'Virginia', 'Washington', 'West Virginia', 'Wisconsin', 'Wyoming');
  EnStateAbbr: array[0..49] of string = (
    'AL', 'AK', 'AZ', 'AR', 'CA', 'CO', 'CT', 'DE', 'FL', 'GA', 'HI', 'ID', 'IL', 'IN', 'IA', 'KS', 'KY', 'LA',
    'ME', 'MD', 'MA', 'MI', 'MN', 'MS', 'MO', 'MT', 'NE', 'NV', 'NH', 'NJ', 'NM', 'NY', 'NC', 'ND', 'OH', 'OK',
    'OR', 'PA', 'RI', 'SC', 'SD', 'TN', 'TX', 'UT', 'VT', 'VA', 'WA', 'WV', 'WI', 'WY');
  PtDdd: array[0..66] of string = (
    '11', '12', '13', '14', '15', '16', '17', '18', '19', '21', '22', '24', '27', '28', '31', '32', '33', '34',
    '35', '37', '38', '41', '42', '43', '44', '45', '46', '47', '48', '49', '51', '53', '54', '55', '61', '62',
    '63', '64', '65', '66', '67', '68', '69', '71', '73', '74', '75', '77', '79', '81', '82', '83', '84', '85',
    '86', '87', '88', '89', '91', '92', '93', '94', '95', '96', '97', '98', '99');
  PtCountry: array[0..19] of string = (
    'Brasil', 'Argentina', 'Uruguai', 'Paraguai', 'Chile', 'Peru', 'Bolívia', 'Colômbia', 'Portugal', 'Espanha',
    'França', 'Itália', 'Alemanha', 'Japão', 'China', 'Canadá', 'México', 'Austrália', 'Angola', 'Moçambique');
  EnCountry: array[0..19] of string = (
    'United States', 'Canada', 'Mexico', 'Brazil', 'Argentina', 'Chile', 'Portugal', 'Spain', 'France', 'Italy',
    'Germany', 'Japan', 'China', 'Australia', 'India', 'Ireland', 'Norway', 'Sweden', 'Kenya', 'Egypt');
  PtCompany: array[0..5] of string = (
    'Ltda.', 'S.A.', 'ME', 'EPP', 'e Filhos', 'e Associados');
  EnCompany: array[0..5] of string = (
    'Inc', 'LLC', 'Group', 'Ltd', 'PLC', 'and Sons');
  PtBusiness: array[0..9] of string = (
    'Comercial', 'Distribuidora', 'Transportes', 'Construtora', 'Padaria', 'Farmácia', 'Supermercado',
    'Metalúrgica', 'Papelaria', 'Oficina');
  Lorem: array[0..99] of string = (
    'lorem', 'ipsum', 'dolor', 'sit', 'amet', 'consectetur', 'adipiscing', 'elit', 'sed', 'do', 'eiusmod',
    'tempor', 'incididunt', 'ut', 'labore', 'et', 'dolore', 'magna', 'aliqua', 'enim', 'ad', 'minim', 'veniam',
    'quis', 'nostrud', 'exercitation', 'ullamco', 'laboris', 'nisi', 'aliquip', 'ex', 'ea', 'commodo',
    'consequat', 'duis', 'aute', 'irure', 'in', 'reprehenderit', 'voluptate', 'velit', 'esse', 'cillum', 'eu',
    'fugiat', 'nulla', 'pariatur', 'excepteur', 'sint', 'occaecat', 'cupidatat', 'non', 'proident', 'sunt',
    'culpa', 'qui', 'officia', 'deserunt', 'mollit', 'anim', 'id', 'est', 'laborum', 'at', 'vero', 'eos',
    'accusamus', 'iusto', 'odio', 'dignissimos', 'ducimus', 'blanditiis', 'praesentium', 'voluptatum', 'deleniti',
    'atque', 'corrupti', 'quos', 'dolores', 'quas', 'molestias', 'similique', 'mollitia', 'animi', 'harum',
    'quidem', 'rerum', 'facilis', 'expedita', 'distinctio', 'nam', 'libero', 'tempore', 'soluta', 'nobis',
    'eligendi', 'optio', 'cumque', 'nihil', 'impedit');
  SafeTld: array[0..2] of string = (
    'com', 'net', 'org');
  FreeMail: array[0..3] of string = (
    'gmail.com', 'hotmail.com', 'outlook.com', 'yahoo.com');
  Agents: array[0..2] of string = (
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0',
    'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148');
  PtMonths: array[0..11] of string = (
    'janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', 'julho', 'agosto', 'setembro', 'outubro',
    'novembro', 'dezembro');
  EnMonths: array[0..11] of string = (
    'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November',
    'December');
  PtDays: array[0..6] of string = (
    'domingo', 'segunda-feira', 'terça-feira', 'quarta-feira', 'quinta-feira', 'sexta-feira', 'sábado');
  EnDays: array[0..6] of string = (
    'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday');
  Zones: array[0..8] of string = (
    'America/Sao_Paulo', 'America/Manaus', 'America/Fortaleza', 'America/New_York', 'America/Los_Angeles',
    'Europe/Lisbon', 'Europe/London', 'Asia/Tokyo', 'UTC');
  PtColors: array[0..14] of string = (
    'preto', 'branco', 'vermelho', 'verde', 'azul', 'amarelo', 'roxo', 'rosa', 'laranja', 'marrom', 'cinza',
    'prata', 'dourado', 'bege', 'vinho');
  EnColors: array[0..14] of string = (
    'black', 'white', 'red', 'green', 'blue', 'yellow', 'purple', 'pink', 'orange', 'brown', 'gray', 'silver',
    'gold', 'beige', 'maroon');
  Extensions: array[0..11] of string = (
    'pdf', 'png', 'jpg', 'txt', 'csv', 'xml', 'json', 'zip', 'docx', 'xlsx', 'mp3', 'mp4');
  Mimes: array[0..9] of string = (
    'application/pdf', 'image/png', 'image/jpeg', 'text/plain', 'text/csv', 'application/xml', 'application/json',
    'application/zip', 'audio/mpeg', 'video/mp4');
  Currencies: array[0..9] of string = (
    'BRL', 'USD', 'EUR', 'GBP', 'ARS', 'JPY', 'CAD', 'CHF', 'AUD', 'CNY');
